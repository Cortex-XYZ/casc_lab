// SPDX-License-Identifier: MIT
pragma solidity 0.8.36;

import {Test} from "forge-std/Test.sol";
import {IEscrow} from "./IEscrow.sol";
import {MockERC20Base} from "./mocks/MockERC20Base.sol";
import {MockERC20} from "./mocks/MockERC20.sol";
import {ReturnsNothingERC20} from "./mocks/ReturnsNothingERC20.sol";
import {ReturnsFalseERC20} from "./mocks/ReturnsFalseERC20.sol";
import {RevertingERC20} from "./mocks/RevertingERC20.sol";
import {FeeOnTransferERC20} from "./mocks/FeeOnTransferERC20.sol";
import {ReenteringERC20} from "./mocks/ReenteringERC20.sol";
import {InflatingERC20} from "./mocks/InflatingERC20.sol";

/// @title EscrowSpec
/// @notice Every named test required by SPEC.md 2.1 and SPEC.md 10.
/// @dev Abstract on purpose. It knows an address and the section 3 interface. It
///      never names an implementation, and after the section 8 amendment it never
///      names a revert selector or a revert string either. A harness supplies
///      `deployEscrow()` and the revert-expectation hooks, and both NaiveEscrow and
///      CascEscrow run this exact file unmodified. If either needs a change here to
///      pass, they are not implementing the same spec and O2.5 is measuring two
///      different contracts.
///
///      Revert encoding is the one thing the two implementations must differ on:
///      NaiveEscrow reverts with strings (SPEC.md 8 rule 3), CascEscrow with custom
///      errors (3.2). SPEC.md 8 rule 1, as amended, routes every escrow-originated
///      revert through a harness hook so this file names neither encoding. See the
///      hook block below.
///
///      Token-originated reverts are different. SPEC.md 5.1, as amended, bubbles a
///      token's own revert unchanged, so the mock supplies the reason and both
///      implementations produce it identically. Those cases (E5, E16) assert the
///      mock's string directly, which is agnostic to the escrow and stronger than a
///      bare revert.
///
///      Test naming: `test_T_<state>_<call>` for the 2.1 transition table,
///      `test_E<n>` for the section 10 edge cases. One test per row.
abstract contract EscrowSpec is Test {
    IEscrow internal escrow;

    MockERC20 internal tokenA;
    MockERC20 internal tokenB;

    address internal maker = makeAddr("maker");
    address internal maker2 = makeAddr("maker2");
    address internal taker = makeAddr("taker");
    address internal stranger = makeAddr("stranger");

    uint128 internal constant AMOUNT_A = 100e18;
    uint128 internal constant AMOUNT_B = 250e18;

    /// @dev The seam. Returns the address of a fresh, empty escrow.
    ///      E17 calls this twice and needs two independent instances.
    function deployEscrow() internal virtual returns (address);

    // ---------------------------------------------------------------------
    // Revert hooks. SPEC.md section 8 rule 1, as amended by A9 and reopened once by
    // A12. Eight hooks, and the list is closed again: one expectation hook per error
    // in 3.2, now six of them, plus two decoders for the re-entrancy cases. A ninth
    // would mean an error was added to 3.2 without amending the spec.
    //
    // NaiveEscrow reverts with strings (rule 3), CascEscrow with custom errors
    // (3.2), so revert data cannot match and must not be expected to. Each harness
    // implements these in its own encoding. This abstract file names no selector and
    // no string.
    //
    // Expectation hooks arm a cheatcode expectation for the VERY NEXT call, exactly
    // like vm.expectRevert. Call the hook, then make the failing call.
    //
    // Decoder hooks answer whether a bytes blob is a given revert. E7 and E9 capture
    // a re-entrant revert inside the malicious token's try/catch; vm.expectRevert
    // cannot reach it because the outer call succeeds.
    // ---------------------------------------------------------------------

    function _expectOrderNotOpen(uint256 id) internal virtual;
    function _expectNotMaker(uint256 id, address caller) internal virtual;
    function _expectZeroAmount() internal virtual;
    function _expectZeroAddress() internal virtual;
    function _expectTransferFailed(address token) internal virtual;
    function _expectAmountOverflow() internal virtual;

    function _isOrderNotOpen(bytes memory err, uint256 id) internal view virtual returns (bool);
    function _isNotMaker(bytes memory err, uint256 id, address caller) internal view virtual returns (bool);

    function setUp() public virtual {
        address deployed = deployEscrow();
        require(
            deployed.code.length > 0,
            "EscrowSpec: no implementation at the address under test. See test/README.md."
        );
        escrow = IEscrow(deployed);

        tokenA = new MockERC20("Token A", "A");
        tokenB = new MockERC20("Token B", "B");
    }

    // ---------------------------------------------------------------------
    // helpers
    // ---------------------------------------------------------------------

    function _openOrder() internal returns (uint256 id) {
        return _openOrderFor(maker, address(tokenA), address(tokenB), AMOUNT_A, AMOUNT_B);
    }

    function _openOrderFor(
        address who,
        address tA,
        address tB,
        uint128 amtA,
        uint128 amtB
    ) internal returns (uint256 id) {
        // Cast to the base: only mint and approve are needed here, and every mock
        // shares those. transfer and transferFrom are the things that differ.
        MockERC20Base(tA).mint(who, amtA);
        vm.startPrank(who);
        MockERC20Base(tA).approve(address(escrow), amtA);
        id = escrow.create(tA, tB, amtA, amtB);
        vm.stopPrank();
    }

    function _fundTaker() internal {
        _fundTakerWith(address(tokenB), AMOUNT_B);
    }

    function _fundTakerWith(address token, uint128 amount) internal {
        MockERC20Base(token).mint(taker, amount);
        vm.prank(taker);
        MockERC20Base(token).approve(address(escrow), amount);
    }

    function _status(uint256 id) internal view returns (IEscrow.Status) {
        return escrow.getOrder(id).status;
    }

    // =====================================================================
    // SPEC.md 2.1, transition table. Twelve cells.
    //
    // The cell (Open, cancel) specifies two outcomes conditioned on the caller,
    // so it gets two tests. Twelve cells, thirteen tests. SPEC.md 2.1 Count note.
    // =====================================================================

    /// @dev Cell (None, create). Issues a new id and moves it to Open.
    ///      4.2 fixes the first issued id at 1, and reserves 0 as the None sentinel.
    function test_T_None_create_IssuesNewIdAndOpens() public {
        assertEq(uint8(_status(1)), uint8(IEscrow.Status.None), "id 1 must be None before create");

        uint256 id = _openOrder();

        assertEq(id, 1, "SPEC 4.2: the first issued id is 1");
        assertEq(uint8(_status(id)), uint8(IEscrow.Status.Open));

        IEscrow.Order memory o = escrow.getOrder(id);
        assertEq(o.maker, maker);
        assertEq(o.tokenA, address(tokenA));
        assertEq(o.tokenB, address(tokenB));
        assertEq(o.amountA, AMOUNT_A);
        assertEq(o.amountB, AMOUNT_B);
    }

    /// @dev Cell (None, fill). An id that was never issued.
    function test_T_None_fill_RevertsOrderNotOpen() public {
        _expectOrderNotOpen(7);
        vm.prank(taker);
        escrow.fill(7);
    }

    /// @dev Cell (None, cancel).
    function test_T_None_cancel_RevertsOrderNotOpen() public {
        _expectOrderNotOpen(7);
        vm.prank(maker);
        escrow.cancel(7);
    }

    /// @dev Cell (Open, create). "issues a new id, does not touch this order".
    function test_T_Open_create_IssuesNewIdAndLeavesOrderUntouched() public {
        uint256 first = _openOrder();
        IEscrow.Order memory before = escrow.getOrder(first);

        uint256 second = _openOrder();

        assertGt(second, first, "create must mint a fresh id");
        assertEq(uint8(_status(second)), uint8(IEscrow.Status.Open));

        IEscrow.Order memory untouched = escrow.getOrder(first);
        assertEq(uint8(untouched.status), uint8(before.status), "create touched an existing order");
        assertEq(untouched.maker, before.maker);
        assertEq(untouched.amountA, before.amountA);
        assertEq(untouched.amountB, before.amountB);
    }

    /// @dev Cell (Open, fill). The settlement path.
    function test_T_Open_fill_MovesToFilled() public {
        uint256 id = _openOrder();
        _fundTaker();

        vm.prank(taker);
        escrow.fill(id);

        assertEq(uint8(_status(id)), uint8(IEscrow.Status.Filled));
        assertEq(tokenA.balanceOf(taker), AMOUNT_A, "taker receives the escrowed tokenA");
        assertEq(tokenB.balanceOf(maker), AMOUNT_B, "maker receives the taker's tokenB");
        assertEq(tokenA.balanceOf(address(escrow)), 0, "escrow retains nothing");
    }

    /// @dev Cell (Open, cancel), maker branch.
    function test_T_Open_cancel_ByMaker_MovesToCancelled() public {
        uint256 id = _openOrder();

        vm.prank(maker);
        escrow.cancel(id);

        assertEq(uint8(_status(id)), uint8(IEscrow.Status.Cancelled));
        assertEq(tokenA.balanceOf(maker), AMOUNT_A, "maker recovers tokenA");
        assertEq(tokenA.balanceOf(address(escrow)), 0);
    }

    /// @dev Cell (Open, cancel), non-maker branch.
    function test_T_Open_cancel_ByNonMaker_RevertsNotMaker() public {
        uint256 id = _openOrder();

        _expectNotMaker(id, stranger);
        vm.prank(stranger);
        escrow.cancel(id);

        assertEq(uint8(_status(id)), uint8(IEscrow.Status.Open), "a failed cancel must not move the order");
    }

    /// @dev Cell (Filled, create).
    function test_T_Filled_create_IssuesNewIdAndLeavesOrderUntouched() public {
        uint256 filled = _openOrder();
        _fundTaker();
        vm.prank(taker);
        escrow.fill(filled);

        uint256 fresh = _openOrder();

        assertGt(fresh, filled);
        assertEq(uint8(_status(fresh)), uint8(IEscrow.Status.Open));
        assertEq(uint8(_status(filled)), uint8(IEscrow.Status.Filled), "create disturbed a Filled order");
    }

    /// @dev Cell (Filled, fill). Double fill. Threat model row 1.
    function test_T_Filled_fill_RevertsOrderNotOpen() public {
        uint256 id = _openOrder();
        _fundTaker();
        vm.prank(taker);
        escrow.fill(id);

        _fundTakerWith(address(tokenB), AMOUNT_B);
        _expectOrderNotOpen(id);
        vm.prank(taker);
        escrow.fill(id);
    }

    /// @dev Cell (Filled, cancel), called by the maker.
    ///      The non-maker branch of this cell is E13, which pins the check ordering.
    function test_T_Filled_cancel_RevertsOrderNotOpen() public {
        uint256 id = _openOrder();
        _fundTaker();
        vm.prank(taker);
        escrow.fill(id);

        _expectOrderNotOpen(id);
        vm.prank(maker);
        escrow.cancel(id);
    }

    /// @dev Cell (Cancelled, create).
    function test_T_Cancelled_create_IssuesNewIdAndLeavesOrderUntouched() public {
        uint256 cancelled = _openOrder();
        vm.prank(maker);
        escrow.cancel(cancelled);

        uint256 fresh = _openOrder();

        assertGt(fresh, cancelled);
        assertEq(uint8(_status(fresh)), uint8(IEscrow.Status.Open));
        assertEq(uint8(_status(cancelled)), uint8(IEscrow.Status.Cancelled), "create disturbed a Cancelled order");
    }

    /// @dev Cell (Cancelled, fill). Fill after cancel. Threat model row 2.
    function test_T_Cancelled_fill_RevertsOrderNotOpen() public {
        uint256 id = _openOrder();
        vm.prank(maker);
        escrow.cancel(id);

        _fundTaker();
        _expectOrderNotOpen(id);
        vm.prank(taker);
        escrow.fill(id);
    }

    /// @dev Cell (Cancelled, cancel). Cancelled is absorbing, including for the maker.
    function test_T_Cancelled_cancel_RevertsOrderNotOpen() public {
        uint256 id = _openOrder();
        vm.prank(maker);
        escrow.cancel(id);

        _expectOrderNotOpen(id);
        vm.prank(maker);
        escrow.cancel(id);
    }

    // =====================================================================
    // SPEC.md 10, named edge cases. E1 through E18.
    // =====================================================================

    /// @dev E1. tokenA == tokenB. A same-token swap at a ratio.
    function test_E1_SameTokenBothSides_Succeeds() public {
        uint128 amtA = 100e18;
        uint128 amtB = 150e18;

        uint256 id = _openOrderFor(maker, address(tokenA), address(tokenA), amtA, amtB);
        _fundTakerWith(address(tokenA), amtB);

        vm.prank(taker);
        escrow.fill(id);

        assertEq(uint8(_status(id)), uint8(IEscrow.Status.Filled));
        assertEq(tokenA.balanceOf(maker), amtB, "maker holds the tokenB leg");
        assertEq(tokenA.balanceOf(taker), amtA, "taker holds the escrowed leg");
        assertEq(tokenA.balanceOf(address(escrow)), 0, "escrow nets to zero on a same-token swap");
    }

    /// @dev E2. Maker fills their own order. No self-fill check exists and none is wanted.
    function test_E2_MakerFillsOwnOrder_Succeeds() public {
        uint256 id = _openOrder();

        tokenB.mint(maker, AMOUNT_B);
        vm.startPrank(maker);
        tokenB.approve(address(escrow), AMOUNT_B);
        escrow.fill(id);
        vm.stopPrank();

        assertEq(uint8(_status(id)), uint8(IEscrow.Status.Filled));
        assertEq(tokenA.balanceOf(maker), AMOUNT_A, "maker gets their own tokenA back");
        assertEq(tokenB.balanceOf(maker), AMOUNT_B, "maker's tokenB round-trips to themselves");
    }

    /// @dev E3. tokenA returns nothing from transfer. The wrapper must accept empty returndata.
    function test_E3_TokenAReturnsNothing_Succeeds() public {
        ReturnsNothingERC20 quiet = new ReturnsNothingERC20("Quiet", "QUIET");
        quiet.mint(maker, AMOUNT_A);

        vm.startPrank(maker);
        quiet.approve(address(escrow), AMOUNT_A);
        uint256 id = escrow.create(address(quiet), address(tokenB), AMOUNT_A, AMOUNT_B);
        vm.stopPrank();

        _fundTaker();
        vm.prank(taker);
        escrow.fill(id);

        assertEq(uint8(_status(id)), uint8(IEscrow.Status.Filled));
        assertEq(quiet.balanceOf(taker), AMOUNT_A, "the silent token still moved");
    }

    /// @dev E4. tokenB returns false from transferFrom. No silent success.
    ///      This is the one failure mode SPEC.md 5.1 assigns to the escrow's own error,
    ///      not to the token: a non-reverting false return. So it goes through the hook.
    function test_E4_TokenBReturnsFalse_RevertsTransferFailed() public {
        ReturnsFalseERC20 liar = new ReturnsFalseERC20("Liar", "LIAR");
        uint256 id = _openOrderFor(maker, address(tokenA), address(liar), AMOUNT_A, AMOUNT_B);

        liar.mint(taker, AMOUNT_B);
        vm.prank(taker);
        liar.approve(address(escrow), AMOUNT_B);

        _expectTransferFailed(address(liar));
        vm.prank(taker);
        escrow.fill(id);

        assertEq(uint8(_status(id)), uint8(IEscrow.Status.Open), "a failed fill must leave the order Open");
    }

    /// @dev E5. tokenA reverts on transfer.
    ///      SPEC.md 5.1, as amended, bubbles the token's own revert unchanged, so both
    ///      implementations surface the identical reason and this test can assert it
    ///      directly without a hook. The mock's transfer reverts with a known string.
    ///      The load-bearing half is still the state assertion: fill writes Filled at
    ///      step 3 of SPEC.md section 7, then the tokenA transfer at step 6 reverts the
    ///      whole transaction, so the Filled write never lands.
    function test_E5_TokenARevertsOnTransfer_WholeTransactionReverts() public {
        RevertingERC20 bomb = new RevertingERC20("Bomb", "BOMB");
        bomb.mint(maker, AMOUNT_A);

        vm.startPrank(maker);
        bomb.approve(address(escrow), AMOUNT_A);
        uint256 id = escrow.create(address(bomb), address(tokenB), AMOUNT_A, AMOUNT_B);
        vm.stopPrank();

        bomb.setRevertOnTransfer(true);
        _fundTaker();

        vm.expectRevert(bytes("RevertingERC20: transfer"));
        vm.prank(taker);
        escrow.fill(id);

        assertEq(uint8(_status(id)), uint8(IEscrow.Status.Open), "the Filled write must have been reverted away");
        assertEq(bomb.balanceOf(address(escrow)), AMOUNT_A, "escrow still holds the deposit");
        assertEq(tokenB.balanceOf(maker), 0, "no leg of the swap settled");
    }

    /// @dev E6. Fee-on-transfer tokenA. The order records the observed delta (SPEC.md 5.2).
    function test_E6_FeeOnTransferTokenA_RecordsObservedDelta() public {
        FeeOnTransferERC20 fee = new FeeOnTransferERC20("Fee", "FEE", 100); // 1 percent
        uint128 requested = 100e18;
        uint128 expectedDelta = 99e18;

        fee.mint(maker, requested);
        vm.startPrank(maker);
        fee.approve(address(escrow), requested);
        uint256 id = escrow.create(address(fee), address(tokenB), requested, AMOUNT_B);
        vm.stopPrank();

        IEscrow.Order memory o = escrow.getOrder(id);
        assertEq(o.amountA, expectedDelta, "SPEC 5.2: record what arrived, not what was asked for");
        assertEq(fee.balanceOf(address(escrow)), expectedDelta, "INV-1 holds at equality with one order");

        _fundTaker();
        vm.prank(taker);
        escrow.fill(id);

        // The taker is paid the recorded delta, minus this token's fee on the way out.
        assertEq(fee.balanceOf(taker), (uint256(expectedDelta) * 99) / 100);
        assertEq(fee.balanceOf(address(escrow)), 0, "no dust stranded for the next maker to lose");
    }

    /// @dev E7. Malicious tokenB re-enters fill on the same id. Reverts OrderNotOpen.
    ///      This is the test SPEC.md section 7 exists to survive. Status is written
    ///      before any external call, so the re-entrant fill sees Filled at step 2.
    ///      The re-entrant revert is escrow-originated, so its encoding differs between
    ///      implementations. The mock caught it as bytes; the `_isOrderNotOpen` decoder
    ///      hook answers whether it is that revert without this file naming the encoding.
    function test_E7_ReentrantFillSameId_RevertsOrderNotOpen() public {
        ReenteringERC20 evil = new ReenteringERC20("Evil", "EVIL");
        uint256 id = _openOrderFor(maker, address(tokenA), address(evil), AMOUNT_A, AMOUNT_B);

        evil.configure(address(escrow), ReenteringERC20.Mode.FillSameId, id, true, true);
        evil.mint(taker, AMOUNT_B);
        vm.prank(taker);
        evil.approve(address(escrow), AMOUNT_B);

        vm.prank(taker);
        escrow.fill(id);

        assertTrue(evil.reentryAttempted(), "the mock never re-entered, so this test proved nothing");
        assertFalse(evil.reentrySucceeded(), "DOUBLE FILL: re-entrant fill on the same id succeeded");
        assertTrue(
            _isOrderNotOpen(evil.lastReentryError(), id),
            "re-entrant fill must be refused with OrderNotOpen"
        );

        assertEq(uint8(_status(id)), uint8(IEscrow.Status.Filled));
        assertEq(tokenA.balanceOf(taker), AMOUNT_A, "the taker was paid exactly once");
    }

    /// @dev E8. Malicious tokenB re-enters fill on a different id. Succeeds. Harmless.
    function test_E8_ReentrantFillDifferentId_SucceedsAndIsHarmless() public {
        ReenteringERC20 evil = new ReenteringERC20("Evil", "EVIL");

        uint256 first = _openOrderFor(maker, address(tokenA), address(evil), AMOUNT_A, AMOUNT_B);
        uint256 second = _openOrderFor(maker2, address(tokenA), address(evil), AMOUNT_A, AMOUNT_B);

        // The token itself becomes the taker of `second` when it re-enters.
        evil.configure(address(escrow), ReenteringERC20.Mode.FillOtherId, second, true, true);
        evil.armAsTaker(AMOUNT_B);

        evil.mint(taker, AMOUNT_B);
        vm.prank(taker);
        evil.approve(address(escrow), AMOUNT_B);

        vm.prank(taker);
        escrow.fill(first);

        assertTrue(evil.reentryAttempted(), "the mock never re-entered, so this test proved nothing");
        assertTrue(evil.reentrySucceeded(), "a fill on an unrelated Open order must not be blocked");

        assertEq(uint8(_status(first)), uint8(IEscrow.Status.Filled));
        assertEq(uint8(_status(second)), uint8(IEscrow.Status.Filled));

        assertEq(tokenA.balanceOf(taker), AMOUNT_A, "outer taker paid once");
        assertEq(tokenA.balanceOf(address(evil)), AMOUNT_A, "re-entrant taker paid once");
        assertEq(tokenA.balanceOf(address(escrow)), 0, "both escrows released, nothing stranded");
        assertEq(evil.balanceOf(maker), AMOUNT_B, "outer maker paid");
        assertEq(evil.balanceOf(maker2), AMOUNT_B, "re-entered maker paid");
    }

    /// @dev E9. Malicious tokenB re-enters cancel. Reverts OrderNotOpen or NotMaker.
    ///      SPEC.md 10 permits either, because which one fires depends on the order the
    ///      token aims at. Here the token re-enters cancel on the id being filled, which
    ///      is already Filled at step 3, so 2.1's ordering note makes it OrderNotOpen.
    ///      The assertion accepts both, per the row as written, through the decoder hooks.
    function test_E9_ReentrantCancel_Reverts() public {
        ReenteringERC20 evil = new ReenteringERC20("Evil", "EVIL");
        uint256 id = _openOrderFor(maker, address(tokenA), address(evil), AMOUNT_A, AMOUNT_B);

        evil.configure(address(escrow), ReenteringERC20.Mode.Cancel, id, true, true);
        evil.mint(taker, AMOUNT_B);
        vm.prank(taker);
        evil.approve(address(escrow), AMOUNT_B);

        vm.prank(taker);
        escrow.fill(id);

        assertTrue(evil.reentryAttempted(), "the mock never re-entered, so this test proved nothing");
        assertFalse(evil.reentrySucceeded(), "a re-entrant cancel of a filled order succeeded");

        bytes memory err = evil.lastReentryError();
        assertTrue(
            _isOrderNotOpen(err, id) || _isNotMaker(err, id, address(evil)),
            "re-entrant cancel must revert OrderNotOpen or NotMaker"
        );

        assertEq(uint8(_status(id)), uint8(IEscrow.Status.Filled), "the order settled as a fill, not a cancel");
    }

    /// @dev E10. Unsolicited donation. INV-1 holds. The donation is unrecoverable.
    ///      SPEC.md 6.1: this is why INV-1 is an inequality. An equality invariant would
    ///      fail here on a donation rather than on a bug.
    function test_E10_DonationToEscrow_InvariantHoldsAndDonationIsStranded() public {
        uint256 id = _openOrder();

        uint256 donation = 5e18;
        tokenA.mint(stranger, donation);
        vm.prank(stranger);
        assertTrue(tokenA.transfer(address(escrow), donation), "donation transfer failed");

        assertGe(
            tokenA.balanceOf(address(escrow)),
            uint256(AMOUNT_A),
            "INV-1: balance must cover the sum of Open amountA"
        );

        _fundTaker();
        vm.prank(taker);
        escrow.fill(id);

        assertEq(tokenA.balanceOf(taker), AMOUNT_A, "the taker is paid the recorded amount, not the balance");
        assertEq(tokenA.balanceOf(address(escrow)), donation, "the donation stays put: documented, not swept");
    }

    /// @dev E11. fill on id 0. Id 0 is the None sentinel and is never issued (SPEC.md 4.2).
    function test_E11_FillOnIdZero_RevertsOrderNotOpen() public {
        _expectOrderNotOpen(0);
        vm.prank(taker);
        escrow.fill(0);
    }

    /// @dev E12. fill on an id above nextId.
    function test_E12_FillOnIdAboveNextId_RevertsOrderNotOpen() public {
        _openOrder(); // nextId is now past 1

        uint256 far = 999_999;
        _expectOrderNotOpen(far);
        vm.prank(taker);
        escrow.fill(far);
    }

    /// @dev E13. Non-maker cancels a Filled order. OrderNotOpen, NOT NotMaker.
    ///      SPEC.md 2.1's ordering note is normative: cancel checks state before
    ///      authorisation. The reverse order leaks whether an id exists to a caller who
    ///      has no business knowing. This test is the only thing pinning that ordering,
    ///      and both implementations must satisfy it identically.
    ///
    ///      The hook is what makes this assertable across encodings: `_expectOrderNotOpen`
    ///      arms the OrderNotOpen expectation in each harness's own form. If a contract
    ///      checked authorisation first, it would revert NotMaker instead, and the hook's
    ///      expectation would not match, so the test fails. That is the whole point of the
    ///      row: OrderNotOpen and not NotMaker.
    function test_E13_NonMakerCancelsFilledOrder_RevertsOrderNotOpenNotNotMaker() public {
        uint256 id = _openOrder();
        _fundTaker();
        vm.prank(taker);
        escrow.fill(id);

        _expectOrderNotOpen(id);
        vm.prank(stranger);
        escrow.cancel(id);
    }

    /// @dev E14. amountA or amountB is 0. Both halves of the row.
    function test_E14_ZeroAmount_RevertsZeroAmount() public {
        tokenA.mint(maker, AMOUNT_A);
        vm.startPrank(maker);
        tokenA.approve(address(escrow), AMOUNT_A);

        _expectZeroAmount();
        escrow.create(address(tokenA), address(tokenB), 0, AMOUNT_B);

        _expectZeroAmount();
        escrow.create(address(tokenA), address(tokenB), AMOUNT_A, 0);

        vm.stopPrank();
    }

    /// @dev E15. Observed delta is 0 despite a non-zero amountA (SPEC.md 5.4).
    ///      A 100 percent fee token delivers nothing. Without the delta rule this would
    ///      open an order backed by no tokens at all.
    function test_E15_ZeroObservedDelta_RevertsZeroAmount() public {
        FeeOnTransferERC20 blackhole = new FeeOnTransferERC20("Blackhole", "HOLE", 10_000);
        blackhole.mint(maker, AMOUNT_A);

        vm.startPrank(maker);
        blackhole.approve(address(escrow), AMOUNT_A);

        _expectZeroAmount();
        escrow.create(address(blackhole), address(tokenB), AMOUNT_A, AMOUNT_B);

        vm.stopPrank();
    }

    /// @dev E16. Maker has not approved tokenA. "Not our error to catch."
    ///      SPEC.md 5.1, as amended, bubbles the token's revert, so both implementations
    ///      surface the mock's own allowance error and this test asserts it directly.
    ///      "Not our error to catch" is exactly the bubbling ruling: the escrow does not
    ///      wrap it in TransferFailed.
    function test_E16_MakerHasNotApproved_Reverts() public {
        tokenA.mint(maker, AMOUNT_A);
        // No approve call. That is the whole test.

        vm.expectRevert(bytes("MockERC20: allowance"));
        vm.prank(maker);
        escrow.create(address(tokenA), address(tokenB), AMOUNT_A, AMOUNT_B);
    }

    /// @dev E17. fill at book size 1 against book size 10,000. O2.4.
    ///
    ///      Read the assertion before reading the number. This asserts that the two
    ///      measurements are EQUAL. It never publishes either one. Under the Monad Foundry
    ///      fork, forge's own gas figure is Ethereum-priced, so no number from this file
    ///      may reach the README; published Monad gas comes from `anvil --monad` receipts
    ///      (see ../performance/). What survives the schedule difference is the equality:
    ///      an array scan costs more at 10,000 than at 1 under every schedule, and a mapping
    ///      costs the same under every schedule. That is the whole content of the book-size
    ///      guard: a regression guard, not evidence.
    ///
    ///      Both arms fill id 1, so the fill calldata is byte-identical across arms and
    ///      the only variable is book size. SPEC.md E17, as amended, requires the two
    ///      arms share the non-zero calldata byte count; filling the same id in both is
    ///      the strict form of that.
    ///
    ///      Each arm also builds its own tokens and actors (A10), so neither inherits
    ///      warm slots or balance history from the other. See `_measureFillOnFreshBook`.
    function test_E17_FillGasIsIndependentOfBookSize() public {
        address secondEscrow = deployEscrow();
        if (secondEscrow == address(escrow)) {
            vm.skip(true); // harness pins one address; E17 needs two independent books
        }

        uint256 smallBookGas = _measureFillOnFreshBook(IEscrow(address(escrow)), 1);
        uint256 largeBookGas = _measureFillOnFreshBook(IEscrow(secondEscrow), 10_000);

        assertEq(
            smallBookGas,
            largeBookGas,
            "O2.4: fill gas moved with book size, so SPEC 4.2's mapping constraint was violated"
        );
    }

    /// @dev Builds a book of `bookSize` orders and fills id 1. Returns gas for the fill
    ///      alone.
    ///
    ///      Every arm gets a fresh tokenA, a fresh tokenB, a fresh maker and a fresh
    ///      taker (A10). This is load-bearing, not hygiene. When the arms shared tokens
    ///      and actors, the second arm inherited warm slots and non-zero balances from
    ///      the first: the taker's tokenA balance and the maker's tokenB balance go
    ///      zero to non-zero in the first arm at roughly 20,000 gas each and non-zero
    ///      to non-zero in the second at roughly 2,900. Measured, that made the second
    ///      arm 43,800 gas cheaper whichever book size ran second, which is a fact
    ///      about measurement order and nothing to do with book size. Fresh state per
    ///      arm removes it, and the book is then the only thing that differs.
    ///
    ///      Both arms fill id 1, so the fill calldata is byte-identical and the
    ///      non-zero byte count matches (A7). The actor labels are derived from
    ///      `bookSize`, which differs between arms, so the two arms get distinct
    ///      addresses.
    function _measureFillOnFreshBook(IEscrow target, uint256 bookSize) internal returns (uint256) {
        MockERC20 armTokenA = new MockERC20("Arm Token A", "ARMA");
        MockERC20 armTokenB = new MockERC20("Arm Token B", "ARMB");
        address armMaker = makeAddr(string.concat("e17Maker", vm.toString(bookSize)));
        address armTaker = makeAddr(string.concat("e17Taker", vm.toString(bookSize)));

        uint256 totalA = AMOUNT_A * bookSize;
        armTokenA.mint(armMaker, totalA);
        vm.startPrank(armMaker);
        armTokenA.approve(address(target), totalA);
        for (uint256 i = 0; i < bookSize; i++) {
            target.create(address(armTokenA), address(armTokenB), AMOUNT_A, AMOUNT_B);
        }
        vm.stopPrank();

        armTokenB.mint(armTaker, AMOUNT_B);
        vm.prank(armTaker);
        armTokenB.approve(address(target), AMOUNT_B);

        vm.prank(armTaker);
        uint256 before = gasleft();
        target.fill(1);
        return before - gasleft();
    }

    /// @dev E18. Zero token address on either side (SPEC.md 5.4, added to section 10 as E18, A6).
    function test_E18_ZeroTokenAddress_RevertsZeroAddress() public {
        vm.startPrank(maker);

        _expectZeroAddress();
        escrow.create(address(0), address(tokenB), AMOUNT_A, AMOUNT_B);

        _expectZeroAddress();
        escrow.create(address(tokenA), address(0), AMOUNT_A, AMOUNT_B);

        vm.stopPrank();
    }

    /// @dev E19. The observed delta exceeds uint128 (SPEC.md 5.2 as amended, A12).
    ///
    ///      The token delivers `amountA + type(uint128).max`, so the delta cannot fit the
    ///      uint128 the spec stores. It is outside the declared token class (5.1) and 5.3
    ///      already excludes this behaviour as unmitigable. The test constructs it anyway
    ///      to pin the boundary, because the boundary is where the two implementations
    ///      previously diverged: CascEscrow truncated at storage and NaiveEscrow truncated
    ///      in the getter, on the same input, while this suite passed. 5.2 now requires an
    ///      explicit check before storing, so both revert here and neither truncates.
    function test_E19_ObservedDeltaExceedsUint128_RevertsAmountOverflow() public {
        InflatingERC20 inflating = new InflatingERC20("Inflating", "INF");
        inflating.mint(maker, AMOUNT_A);
        inflating.setBonus(type(uint128).max);

        vm.startPrank(maker);
        inflating.approve(address(escrow), AMOUNT_A);

        _expectAmountOverflow();
        escrow.create(address(inflating), address(tokenB), AMOUNT_A, AMOUNT_B);

        vm.stopPrank();
    }
}
