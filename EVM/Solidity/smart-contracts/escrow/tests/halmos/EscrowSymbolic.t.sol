// SPDX-License-Identifier: MIT
pragma solidity 0.8.36;

import {Test} from "forge-std/Test.sol";
import {IEscrow} from "../IEscrow.sol";
import {CascEscrow} from "../../contract/CascEscrow.sol";
import {NaiveEscrow} from "../../contract/NaiveEscrow.sol";
import {MockERC20} from "../mocks/MockERC20.sol";

/// @title EscrowSymbolic
/// @notice Symbolic proofs of the escrow properties, discharged by Halmos over the full
///         input range rather than sampled by a fuzzer.
/// @dev Abstract and address-driven, the same shape as EscrowSpec and EscrowInvariants:
///      one spec, both implementations. `deployEscrow` is the only thing the subclasses
///      supply, so CascEscrow and NaiveEscrow run this exact file. A property that holds
///      here holds for both, which is the O2.5 claim made formal.
///
///      Halmos runs only functions named `check_*`, so the frozen forge suites
///      (`test_*`, `invariant_*`, `testFuzz_*`) are never executed here. This file is new
///      and imports the frozen files read-only; it changes no bytecode.
///
///      Each property fixes the token to the compliant MockERC20 (SPEC.md 5.1 standard
///      class) and leaves the amounts, and where it matters the caller, symbolic. Halmos
///      executes the token bytecode symbolically too, so `balanceOf`, `transferFrom` and
///      the observed-delta reads inside `create` are all under the solver. A pass is a
///      proof for every input the assumptions admit, not for a sample of them.
///
///      Fee-on-transfer and returns-nothing tokens, the overflow boundary, and reentrancy
///      stay with the forge suite (EscrowInvariants, EscrowDifferential, named tests
///      E7-E9). Those need concrete adversarial bytecode or a 10,000-order book that
///      symbolic execution does not price well. The division is the same one
///      SUITE_STRENGTH.md draws between the differential arm and the spec arm: stated so
///      an absence here reads as scope, not as a gap.
///
///      Reproduce: see tests/halmos/README.md.
abstract contract EscrowSymbolic is Test {
    IEscrow internal escrow;
    MockERC20 internal tokenA;
    MockERC20 internal tokenB;

    address internal maker = address(0xA11CE);
    address internal taker = address(0xB0B);

    function deployEscrow() internal virtual returns (address);

    function setUp() public {
        escrow = IEscrow(deployEscrow());
        tokenA = new MockERC20("TokenA", "A");
        tokenB = new MockERC20("TokenB", "B");
    }

    /// @dev Open an order as `maker`, funding and approving exactly what `create` needs.
    ///      Standard token, so the observed delta equals `amountA` and the create cannot
    ///      hit the zero-delta or overflow branch. Returns the issued id.
    function _open(uint128 amountA, uint128 amountB) internal returns (uint256 id) {
        tokenA.mint(maker, amountA);
        vm.startPrank(maker);
        tokenA.approve(address(escrow), amountA);
        id = escrow.create(address(tokenA), address(tokenB), amountA, amountB);
        vm.stopPrank();
    }

    // =====================================================================
    // Value conservation. SPEC.md section 6, INV-1, stated as an equality on
    // the standard token where no donation is in play.
    // =====================================================================

    /// @dev A successful create pulls exactly `amountA` into the escrow and stores that
    ///      same number. The observed-delta rule (5.2) is proven exact on the standard
    ///      token: stored amountA == transferred amountA == escrow balance gain.
    function check_create_conserves_and_records_exact(uint128 amountA, uint128 amountB) public {
        vm.assume(amountA > 0);
        vm.assume(amountB > 0);

        uint256 escrowBefore = tokenA.balanceOf(address(escrow));

        uint256 id = _open(amountA, amountB);

        IEscrow.Order memory o = escrow.getOrder(id);
        assertEq(uint256(o.amountA), uint256(amountA), "stored amountA != requested amountA");
        assertEq(uint256(o.amountB), uint256(amountB), "stored amountB != requested amountB");
        assertEq(o.maker, maker, "maker not recorded");
        assertTrue(o.status == IEscrow.Status.Open, "order not Open after create");
        assertEq(
            tokenA.balanceOf(address(escrow)),
            escrowBefore + amountA,
            "escrow balance gain != amountA"
        );
    }

    /// @dev A fill moves value both ways and leaves nothing stranded: the taker pays
    ///      amountB of tokenB to the maker and receives amountA of tokenA from the escrow,
    ///      and the escrow's tokenA balance falls by exactly amountA.
    function check_fill_conserves_both_legs(uint128 amountA, uint128 amountB) public {
        vm.assume(amountA > 0);
        vm.assume(amountB > 0);

        uint256 id = _open(amountA, amountB);

        // Fund and approve the taker for the tokenB leg.
        tokenB.mint(taker, amountB);
        vm.prank(taker);
        tokenB.approve(address(escrow), amountB);

        uint256 escrowAbefore = tokenA.balanceOf(address(escrow));
        uint256 takerAbefore = tokenA.balanceOf(taker);
        uint256 makerBbefore = tokenB.balanceOf(maker);
        uint256 takerBbefore = tokenB.balanceOf(taker);

        vm.prank(taker);
        escrow.fill(id);

        assertEq(tokenA.balanceOf(address(escrow)), escrowAbefore - amountA, "escrow tokenA not released");
        assertEq(tokenA.balanceOf(taker), takerAbefore + amountA, "taker did not receive tokenA");
        assertEq(tokenB.balanceOf(maker), makerBbefore + amountB, "maker did not receive tokenB");
        assertEq(tokenB.balanceOf(taker), takerBbefore - amountB, "taker tokenB not debited");

        IEscrow.Order memory o = escrow.getOrder(id);
        assertTrue(o.status == IEscrow.Status.Filled, "order not Filled after fill");
    }

    /// @dev A maker cancel returns the full escrowed amountA to the maker and empties the
    ///      escrow of it, with no residue.
    function check_cancel_restores_maker(uint128 amountA, uint128 amountB) public {
        vm.assume(amountA > 0);
        vm.assume(amountB > 0);

        uint256 id = _open(amountA, amountB);

        uint256 escrowBefore = tokenA.balanceOf(address(escrow));
        uint256 makerBefore = tokenA.balanceOf(maker);

        vm.prank(maker);
        escrow.cancel(id);

        assertEq(tokenA.balanceOf(maker), makerBefore + amountA, "maker not made whole on cancel");
        assertEq(tokenA.balanceOf(address(escrow)), escrowBefore - amountA, "escrow tokenA not returned");

        IEscrow.Order memory o = escrow.getOrder(id);
        assertTrue(o.status == IEscrow.Status.Cancelled, "order not Cancelled after cancel");
    }

    // =====================================================================
    // Access control and the state machine. SPEC.md section 2.
    // =====================================================================

    /// @dev Only the maker can cancel. For every caller other than the maker, cancel of an
    ///      Open order reverts and leaves the order Open. The caller is symbolic.
    function check_cancel_only_maker(address caller, uint128 amountA, uint128 amountB) public {
        vm.assume(amountA > 0);
        vm.assume(amountB > 0);
        vm.assume(caller != maker);

        uint256 id = _open(amountA, amountB);

        vm.prank(caller);
        try escrow.cancel(id) {
            assertTrue(false, "a non-maker cancelled an Open order");
        } catch {
            IEscrow.Order memory o = escrow.getOrder(id);
            assertTrue(o.status == IEscrow.Status.Open, "order left Open after failed cancel");
        }
    }

    /// @dev Filled is absorbing (INV-2). Once an order is Filled, a second fill and any
    ///      cancel both revert, whoever calls them. Caller is symbolic.
    function check_filled_is_absorbing(address caller, uint128 amountA, uint128 amountB) public {
        vm.assume(amountA > 0);
        vm.assume(amountB > 0);

        uint256 id = _open(amountA, amountB);

        tokenB.mint(taker, amountB);
        vm.prank(taker);
        tokenB.approve(address(escrow), amountB);
        vm.prank(taker);
        escrow.fill(id);

        vm.prank(caller);
        try escrow.fill(id) {
            assertTrue(false, "a Filled order was filled again");
        } catch {}

        vm.prank(caller);
        try escrow.cancel(id) {
            assertTrue(false, "a Filled order was cancelled");
        } catch {}

        IEscrow.Order memory o = escrow.getOrder(id);
        assertTrue(o.status == IEscrow.Status.Filled, "Filled status changed");
    }

    /// @dev Cancelled is absorbing (INV-2). Mirror of the Filled case.
    function check_cancelled_is_absorbing(address caller, uint128 amountA, uint128 amountB) public {
        vm.assume(amountA > 0);
        vm.assume(amountB > 0);

        uint256 id = _open(amountA, amountB);

        vm.prank(maker);
        escrow.cancel(id);

        vm.prank(caller);
        try escrow.fill(id) {
            assertTrue(false, "a Cancelled order was filled");
        } catch {}

        vm.prank(caller);
        try escrow.cancel(id) {
            assertTrue(false, "a Cancelled order was cancelled again");
        } catch {}

        IEscrow.Order memory o = escrow.getOrder(id);
        assertTrue(o.status == IEscrow.Status.Cancelled, "Cancelled status changed");
    }

    // =====================================================================
    // Input validation. SPEC.md section 6, INV-3.
    // =====================================================================

    /// @dev create rejects a zero amount on either side, so no Open order can carry a zero
    ///      amountA or amountB. The assumption sweeps both the amountA==0 and amountB==0
    ///      faces of the boundary.
    function check_create_rejects_zero_amount(uint128 amountA, uint128 amountB) public {
        vm.assume(amountA == 0 || amountB == 0);

        tokenA.mint(maker, amountA);
        vm.startPrank(maker);
        tokenA.approve(address(escrow), amountA);
        try escrow.create(address(tokenA), address(tokenB), amountA, amountB) returns (uint256) {
            assertTrue(false, "create accepted a zero amount");
        } catch {}
        vm.stopPrank();
    }
}

/// @notice CascEscrow under the symbolic spec. Run: halmos --contract CascEscrowSymbolic.
contract CascEscrowSymbolic is EscrowSymbolic {
    function deployEscrow() internal override returns (address) {
        return address(new CascEscrow());
    }
}

/// @notice NaiveEscrow under the same spec. Run: halmos --contract NaiveEscrowSymbolic.
contract NaiveEscrowSymbolic is EscrowSymbolic {
    function deployEscrow() internal override returns (address) {
        return address(new NaiveEscrow());
    }
}
