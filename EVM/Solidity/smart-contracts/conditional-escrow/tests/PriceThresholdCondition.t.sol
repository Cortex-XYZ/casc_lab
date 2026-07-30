// SPDX-License-Identifier: MIT
pragma solidity 0.8.36;

import {Test} from "forge-std/Test.sol";
import {ConditionalEscrow} from "../contract/ConditionalEscrow.sol";
import {PriceThresholdCondition} from "../contract/PriceThresholdCondition.sol";
import {MockAggregator} from "./mocks/MockAggregator.sol";
import {MockERC20} from "./mocks/MockERC20.sol";

/// @title PriceThresholdConditionTest
/// @notice The reference synchronous adapter: threshold logic in both directions, and every guard
///         (staleness, future-dated, missing, and non-positive answers). Plus an end-to-end test
///         that drives a real escrow fill through the adapter over a mock feed.
contract PriceThresholdConditionTest is Test {
    MockAggregator feed;

    uint256 constant NOW = 1_000_000;
    int256 constant STRIKE = 3_000e8; // feed uses 8 decimals
    uint256 constant MAX_STALE = 3600;

    function setUp() public {
        vm.warp(NOW);
        feed = new MockAggregator();
    }

    function _cond(PriceThresholdCondition.Direction dir) internal returns (PriceThresholdCondition) {
        return new PriceThresholdCondition(address(feed), STRIKE, dir, MAX_STALE);
    }

    // ---- constructor ----

    function test_constructor_ZeroFeed_Reverts() public {
        vm.expectRevert(PriceThresholdCondition.ZeroFeed.selector);
        new PriceThresholdCondition(address(0), STRIKE, PriceThresholdCondition.Direction.AtOrAbove, MAX_STALE);
    }

    function test_constructor_ZeroStaleness_Reverts() public {
        vm.expectRevert(PriceThresholdCondition.ZeroStaleness.selector);
        new PriceThresholdCondition(address(feed), STRIKE, PriceThresholdCondition.Direction.AtOrAbove, 0);
    }

    function test_constructor_ReadsFeedDecimals() public {
        feed.setDecimals(18);
        PriceThresholdCondition c = _cond(PriceThresholdCondition.Direction.AtOrAbove);
        assertEq(c.feedDecimals(), 18);
    }

    // ---- AtOrAbove ----

    function test_AtOrAbove_Above_True() public {
        feed.set(STRIKE + 1, NOW);
        assertTrue(_cond(PriceThresholdCondition.Direction.AtOrAbove).isMet());
    }

    function test_AtOrAbove_Equal_True() public {
        feed.set(STRIKE, NOW);
        assertTrue(_cond(PriceThresholdCondition.Direction.AtOrAbove).isMet());
    }

    function test_AtOrAbove_Below_False() public {
        feed.set(STRIKE - 1, NOW);
        assertFalse(_cond(PriceThresholdCondition.Direction.AtOrAbove).isMet());
    }

    // ---- AtOrBelow ----

    function test_AtOrBelow_Below_True() public {
        feed.set(STRIKE - 1, NOW);
        assertTrue(_cond(PriceThresholdCondition.Direction.AtOrBelow).isMet());
    }

    function test_AtOrBelow_Equal_True() public {
        feed.set(STRIKE, NOW);
        assertTrue(_cond(PriceThresholdCondition.Direction.AtOrBelow).isMet());
    }

    function test_AtOrBelow_Above_False() public {
        feed.set(STRIKE + 1, NOW);
        assertFalse(_cond(PriceThresholdCondition.Direction.AtOrBelow).isMet());
    }

    // ---- guards ----

    function test_Stale_Reverts() public {
        feed.set(STRIKE + 1, NOW - MAX_STALE - 1);
        PriceThresholdCondition c = _cond(PriceThresholdCondition.Direction.AtOrAbove);
        vm.expectRevert(
            abi.encodeWithSelector(PriceThresholdCondition.StalePrice.selector, NOW - MAX_STALE - 1, NOW)
        );
        c.isMet();
    }

    function test_FreshAtExactBoundary_Ok() public {
        // Age exactly maxStaleness is still fresh.
        feed.set(STRIKE + 1, NOW - MAX_STALE);
        assertTrue(_cond(PriceThresholdCondition.Direction.AtOrAbove).isMet());
    }

    function test_FutureTimestamp_Reverts() public {
        feed.set(STRIKE + 1, NOW + 1);
        PriceThresholdCondition c = _cond(PriceThresholdCondition.Direction.AtOrAbove);
        vm.expectRevert(
            abi.encodeWithSelector(PriceThresholdCondition.StalePrice.selector, NOW + 1, NOW)
        );
        c.isMet();
    }

    function test_ZeroUpdatedAt_Reverts() public {
        feed.set(STRIKE + 1, 0);
        PriceThresholdCondition c = _cond(PriceThresholdCondition.Direction.AtOrAbove);
        vm.expectRevert(abi.encodeWithSelector(PriceThresholdCondition.StalePrice.selector, 0, NOW));
        c.isMet();
    }

    function test_ZeroAnswer_Reverts() public {
        feed.set(0, NOW);
        PriceThresholdCondition c = _cond(PriceThresholdCondition.Direction.AtOrAbove);
        vm.expectRevert(abi.encodeWithSelector(PriceThresholdCondition.BadAnswer.selector, int256(0)));
        c.isMet();
    }

    function test_NegativeAnswer_Reverts() public {
        feed.set(-1, NOW);
        PriceThresholdCondition c = _cond(PriceThresholdCondition.Direction.AtOrAbove);
        vm.expectRevert(abi.encodeWithSelector(PriceThresholdCondition.BadAnswer.selector, int256(-1)));
        c.isMet();
    }

    // ---- end to end through a real escrow ----

    function test_EndToEnd_FillGatedByPrice() public {
        ConditionalEscrow escrow = new ConditionalEscrow();
        MockERC20 tokenA = new MockERC20("A", "A");
        MockERC20 tokenB = new MockERC20("B", "B");
        PriceThresholdCondition c = _cond(PriceThresholdCondition.Direction.AtOrAbove);

        address maker = makeAddr("maker");
        address taker = makeAddr("taker");
        tokenA.mint(maker, 1_000e18);
        tokenB.mint(taker, 2_000e18);
        vm.prank(maker);
        tokenA.approve(address(escrow), type(uint256).max);
        vm.prank(taker);
        tokenB.approve(address(escrow), type(uint256).max);

        vm.prank(maker);
        uint256 id = escrow.create(address(tokenA), address(tokenB), 1_000e18, 2_000e18, address(c));

        // Below strike: fill is refused.
        feed.set(STRIKE - 1, NOW);
        vm.expectRevert(abi.encodeWithSelector(ConditionalEscrow.ConditionNotMet.selector, id));
        vm.prank(taker);
        escrow.fill(id);

        // At or above strike: fill settles.
        feed.set(STRIKE, NOW);
        vm.prank(taker);
        escrow.fill(id);
        assertTrue(escrow.getOrder(id).status == ConditionalEscrow.Status.Filled);
        assertEq(tokenA.balanceOf(taker), 1_000e18);
        assertEq(tokenB.balanceOf(maker), 2_000e18);
    }

    function test_EndToEnd_StaleFeedBubbles() public {
        ConditionalEscrow escrow = new ConditionalEscrow();
        MockERC20 tokenA = new MockERC20("A", "A");
        MockERC20 tokenB = new MockERC20("B", "B");
        PriceThresholdCondition c = _cond(PriceThresholdCondition.Direction.AtOrAbove);

        address maker = makeAddr("maker");
        address taker = makeAddr("taker");
        tokenA.mint(maker, 1_000e18);
        tokenB.mint(taker, 2_000e18);
        vm.prank(maker);
        tokenA.approve(address(escrow), type(uint256).max);
        vm.prank(taker);
        tokenB.approve(address(escrow), type(uint256).max);

        vm.prank(maker);
        uint256 id = escrow.create(address(tokenA), address(tokenB), 1_000e18, 2_000e18, address(c));

        // A stale feed makes the condition revert, and the escrow bubbles that reason.
        feed.set(STRIKE + 1, NOW - MAX_STALE - 1);
        vm.expectRevert(
            abi.encodeWithSelector(PriceThresholdCondition.StalePrice.selector, NOW - MAX_STALE - 1, NOW)
        );
        vm.prank(taker);
        escrow.fill(id);
    }
}
