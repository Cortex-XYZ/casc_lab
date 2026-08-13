// SPDX-License-Identifier: MIT
pragma solidity 0.8.36;

import {Test} from "forge-std/Test.sol";
import {IEscrow} from "./IEscrow.sol";
import {MockERC20} from "./mocks/MockERC20.sol";
import {ReenteringERC20} from "./mocks/ReenteringERC20.sol";

/// @title EscrowReentryCreate
/// @notice `SPEC.md` section 10, E20. The fourth re-entrancy case: a malicious token
///         that re-enters `create` from inside a `fill`.
/// @dev O1.7 requires "a malicious token that re-enters every entry point at every
///      hook point". E7, E8 and E9 cover `fill` on the same id, `fill` on a different
///      id, and `cancel`. `create` was the entry point with no test, and
///      `ReenteringERC20` has carried a `Create` mode that nothing exercised. This
///      file is that test.
///
///      **FROZEN.** `git diff` on this file must be empty for the rest of iteration 1,
///      the same rule that governs `EscrowSpec.t.sol` and `EscrowInvariants.t.sol`.
///      Ruled by the working group lead on 2026-07-21 in the same ruling that created
///      `SPEC.md` section 10 E20. See `SECURITY.md`.
///
///      **Why this is a separate file and not a row in EscrowSpec.t.sol.**
///      `EscrowSpec.t.sol` was already frozen when this case was found, and `git diff`
///      on it must stay empty. Adding a row there is an edit to a frozen file, so it
///      was not made. This file keeps the property the freeze exists to protect: it is
///      abstract, it names no implementation and no revert encoding, and both
///      CascEscrow and NaiveEscrow run it unmodified through the same `deployEscrow`
///      seam.
///
///      **No new hook.** The eight-hook list stays closed. A re-entrant `create`
///      succeeds, so there is no escrow-originated revert to expect or decode.
///      `SPEC.md` 2.1 makes `create` uniform across all four states: it never
///      operates on an existing order, so there is no state in which it is refused.
///
///      **What this file does NOT cover, and it matters.** It re-enters `create` from
///      inside a `fill`, where the escrowed token and the callback token are
///      different. That case is harmless. Re-entering `create` from inside `create`'s
///      own token pull, on the same token, is not harmless: the inner deposit lands
///      before the outer `balanceOf` is read and the outer order's observed delta
///      absorbs it, breaking INV-1. That is reported in `SECURITY.md` as a
///      finding against `SPEC.md` 5.3 and is deliberately not tested here, because its
///      assertions would state a defect and a green suite that asserts a defect is
///      worse than no test. Do not read this file as covering `create` re-entrancy in
///      general. It covers one hook position of two.
abstract contract EscrowReentryCreate is Test {
    IEscrow internal escrow;

    MockERC20 internal tokenA;
    ReenteringERC20 internal evil;

    address internal maker = makeAddr("reentryMaker");
    address internal taker = makeAddr("reentryTaker");

    uint128 internal constant AMOUNT_A = 100e18;
    uint128 internal constant AMOUNT_B = 250e18;

    /// @dev The same seam EscrowSpec uses. Returns a fresh, empty escrow.
    function deployEscrow() internal virtual returns (address);

    function setUp() public virtual {
        address deployed = deployEscrow();
        require(
            deployed.code.length > 0,
            "EscrowReentryCreate: no implementation at the address under test."
        );
        escrow = IEscrow(deployed);

        tokenA = new MockERC20("Token A", "A");
        evil = new ReenteringERC20("Evil", "EVIL");
    }

    /// @dev E20. A re-entrant `create` succeeds, and that is the specified behaviour
    ///      rather than a hole. `SPEC.md` 2.1 gives `create` a uniform column: it mints
    ///      a fresh id and never touches an existing order, so there is no state from
    ///      which it must be refused. The property worth asserting is not that the
    ///      re-entry fails. It is that the order opened from inside a half-settled
    ///      `fill` is an ordinary order, that it is backed by tokens that actually
    ///      arrived, and that the outer order and the outer settlement are unaffected.
    ///
    ///      The token re-enters after its own ledger update, which is the ERC777
    ///      `tokensReceived` position and the one that favours an attacker: balances
    ///      already look settled when the escrow is re-entered.
    function test_E20_ReentrantCreateDuringFill_SucceedsAndLeavesOuterOrderUntouched() public {
        // Order 1: tokenA escrowed, the malicious token as tokenB.
        tokenA.mint(maker, AMOUNT_A);
        vm.startPrank(maker);
        tokenA.approve(address(escrow), AMOUNT_A);
        uint256 outer = escrow.create(address(tokenA), address(evil), AMOUNT_A, AMOUNT_B);
        vm.stopPrank();

        // The token opens an order of its own when it gets control. It is both maker
        // and both token legs of that order, so it needs a balance and an allowance.
        evil.configure(address(escrow), ReenteringERC20.Mode.Create, 0, true, true);
        evil.armAsTaker(1);

        evil.mint(taker, AMOUNT_B);
        vm.prank(taker);
        evil.approve(address(escrow), AMOUNT_B);

        IEscrow.Order memory before = escrow.getOrder(outer);

        vm.prank(taker);
        escrow.fill(outer);

        assertTrue(evil.reentryAttempted(), "the mock never re-entered, so this test proved nothing");
        assertTrue(evil.reentrySucceeded(), "SPEC 2.1: create is permitted from every state");

        // The outer order settled as an ordinary fill and nothing about it moved.
        IEscrow.Order memory settled = escrow.getOrder(outer);
        assertEq(uint8(settled.status), uint8(IEscrow.Status.Filled));
        assertEq(settled.maker, before.maker, "re-entrant create rewrote the outer order's maker");
        assertEq(settled.tokenA, before.tokenA);
        assertEq(settled.tokenB, before.tokenB);
        assertEq(settled.amountA, before.amountA, "re-entrant create rewrote the outer order's amountA");
        assertEq(settled.amountB, before.amountB);

        // The order the token opened is an ordinary Open order at a fresh id, backed
        // by the one token unit that actually arrived. SPEC.md 5.2 applies inside a
        // re-entry exactly as it does outside one.
        uint256 inner = outer + 1;
        IEscrow.Order memory opened = escrow.getOrder(inner);
        assertEq(uint8(opened.status), uint8(IEscrow.Status.Open), "the re-entrant create issued no order");
        assertEq(opened.maker, address(evil), "the re-entrant order's maker is the token that opened it");
        assertEq(opened.tokenA, address(evil));
        assertEq(opened.tokenB, address(evil));
        assertEq(opened.amountA, 1, "SPEC 5.2: the re-entrant order records the observed delta");
        assertEq(opened.amountB, 1);

        // The outer settlement completed in full, and the escrow holds exactly the
        // re-entrant order's backing and nothing more.
        assertEq(tokenA.balanceOf(taker), AMOUNT_A, "the outer taker was paid");
        assertEq(evil.balanceOf(maker), AMOUNT_B, "the outer maker was paid");
        assertEq(tokenA.balanceOf(address(escrow)), 0, "the outer escrow released everything");
        assertEq(evil.balanceOf(address(escrow)), 1, "INV-1: the escrow covers the order it now holds");
    }
}
