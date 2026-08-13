// SPDX-License-Identifier: MIT
pragma solidity 0.8.36;

import {Test} from "forge-std/Test.sol";
import {ConditionalEscrow} from "../../contract/ConditionalEscrow.sol";
import {MockERC20} from "../mocks/MockERC20.sol";
import {MockCondition} from "../mocks/MockCondition.sol";

/// @title ConditionalEscrowSymbolic
/// @notice Halmos symbolic proofs for the conditional swap variant, over the full input range.
/// @dev Same shape as the sibling variants' tests/halmos. Halmos runs only `check_*`, so the forge
///      suites are untouched. Standard MockERC20 for both legs, a MockCondition for the oracle seam
///      with a symbolic met flag, and symbolic amounts and callers. A pass is a proof under the
///      stated assumptions. Reproduce: see tests/halmos/README.md.
contract ConditionalEscrowSymbolic is Test {
    ConditionalEscrow escrow;
    MockERC20 tokenA;
    MockERC20 tokenB;
    MockCondition cond;

    address maker = address(0xA11CE);
    address taker = address(0xB0B);

    function setUp() public {
        escrow = new ConditionalEscrow();
        tokenA = new MockERC20("A", "A");
        tokenB = new MockERC20("B", "B");
        cond = new MockCondition();
    }

    function _create(uint128 amountA, uint128 amountB) internal returns (uint256 id) {
        tokenA.mint(maker, amountA);
        vm.startPrank(maker);
        tokenA.approve(address(escrow), amountA);
        id = escrow.create(address(tokenA), address(tokenB), amountA, amountB, address(cond));
        vm.stopPrank();
    }

    /// @dev A successful create pulls exactly amountA, records it and the condition, status Open.
    function check_create_conserves_and_records(uint128 amountA, uint128 amountB) public {
        vm.assume(amountA > 0);
        vm.assume(amountB > 0);

        uint256 escrowBefore = tokenA.balanceOf(address(escrow));
        uint256 id = _create(amountA, amountB);

        ConditionalEscrow.Order memory o = escrow.getOrder(id);
        assertEq(uint256(o.amountA), uint256(amountA), "stored amountA wrong");
        assertEq(uint256(o.amountB), uint256(amountB), "stored amountB wrong");
        assertEq(o.maker, maker, "maker not recorded");
        assertEq(o.condition, address(cond), "condition not recorded");
        assertTrue(o.status == ConditionalEscrow.Status.Open, "not Open");
        assertEq(tokenA.balanceOf(address(escrow)), escrowBefore + amountA, "balance gain != amountA");
    }

    /// @dev With the condition met, fill swaps exactly: tokenB to the maker, tokenA to the taker.
    function check_fill_met_conserves(uint128 amountA, uint128 amountB) public {
        vm.assume(amountA > 0);
        vm.assume(amountB > 0);
        uint256 id = _create(amountA, amountB);
        cond.set(true);

        tokenB.mint(taker, amountB);
        vm.startPrank(taker);
        tokenB.approve(address(escrow), amountB);

        uint256 makerBBefore = tokenB.balanceOf(maker);
        uint256 takerABefore = tokenA.balanceOf(taker);
        escrow.fill(id);
        vm.stopPrank();

        assertEq(tokenB.balanceOf(maker), makerBBefore + amountB, "maker not paid tokenB exactly");
        assertEq(tokenA.balanceOf(taker), takerABefore + amountA, "taker not paid tokenA exactly");
        assertTrue(escrow.getOrder(id).status == ConditionalEscrow.Status.Filled, "not Filled");
    }

    /// @dev The condition gate. With a symbolic met flag: a fill succeeds exactly when met is true,
    ///      and when false it reverts and the order stays Open. Proves the oracle seam is the sole
    ///      gate on settlement.
    function check_fill_respects_condition(uint128 amountA, uint128 amountB, bool met) public {
        vm.assume(amountA > 0);
        vm.assume(amountB > 0);
        uint256 id = _create(amountA, amountB);
        cond.set(met);

        tokenB.mint(taker, amountB);
        vm.startPrank(taker);
        tokenB.approve(address(escrow), amountB);
        try escrow.fill(id) {
            assertTrue(met, "fill succeeded while condition was not met");
            assertTrue(escrow.getOrder(id).status == ConditionalEscrow.Status.Filled);
        } catch {
            assertTrue(!met, "fill reverted while condition was met");
            assertTrue(escrow.getOrder(id).status == ConditionalEscrow.Status.Open);
        }
        vm.stopPrank();
    }

    /// @dev cancel by the maker returns tokenA exactly and moves to Cancelled.
    function check_cancel_returns_to_maker(uint128 amountA, uint128 amountB) public {
        vm.assume(amountA > 0);
        vm.assume(amountB > 0);
        uint256 id = _create(amountA, amountB);

        uint256 makerABefore = tokenA.balanceOf(maker);
        vm.prank(maker);
        escrow.cancel(id);

        assertEq(tokenA.balanceOf(maker), makerABefore + amountA, "maker not refunded exactly");
        assertTrue(escrow.getOrder(id).status == ConditionalEscrow.Status.Cancelled, "not Cancelled");
    }

    /// @dev Only the maker can cancel. Any other caller reverts and the order stays Open.
    function check_cancel_only_maker(address caller, uint128 amountA, uint128 amountB) public {
        vm.assume(amountA > 0);
        vm.assume(amountB > 0);
        vm.assume(caller != maker);
        uint256 id = _create(amountA, amountB);

        vm.prank(caller);
        try escrow.cancel(id) {
            assertTrue(false, "non-maker cancelled");
        } catch {
            assertTrue(escrow.getOrder(id).status == ConditionalEscrow.Status.Open);
        }
    }

    /// @dev create rejects a zero requested amount, so no Open order carries a zero amountA.
    function check_create_rejects_zero_amount(uint128 amountB) public {
        vm.assume(amountB > 0);
        vm.startPrank(maker);
        try escrow.create(address(tokenA), address(tokenB), 0, amountB, address(cond)) returns (uint256) {
            assertTrue(false, "create accepted zero amountA");
        } catch {}
        vm.stopPrank();
    }
}
