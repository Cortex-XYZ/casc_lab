// SPDX-License-Identifier: MIT
pragma solidity 0.8.36;

import {Test} from "forge-std/Test.sol";
import {ConditionalEscrow, IERC20, ICondition} from "../contract/ConditionalEscrow.sol";
import {MockERC20Base} from "./mocks/MockERC20Base.sol";
import {MockERC20} from "./mocks/MockERC20.sol";
import {MockCondition} from "./mocks/MockCondition.sol";
import {ReturnsNothingERC20} from "./mocks/ReturnsNothingERC20.sol";
import {ReturnsFalseERC20} from "./mocks/ReturnsFalseERC20.sol";
import {RevertingERC20} from "./mocks/RevertingERC20.sol";
import {FeeOnTransferERC20} from "./mocks/FeeOnTransferERC20.sol";
import {InflatingERC20} from "./mocks/InflatingERC20.sol";

/// @title ConditionalEscrowTest
/// @notice Transition table, condition gating, named edge cases, reentrancy, and value conservation
///         for the conditional swap variant. SPEC.md sections 2.1 and 10.
contract ConditionalEscrowTest is Test {
    ConditionalEscrow escrow;
    MockERC20 tokenA;
    MockERC20 tokenB;
    MockCondition cond;

    address maker = makeAddr("maker");
    address taker = makeAddr("taker");
    address other = makeAddr("other");

    uint128 constant AMOUNT_A = 1_000e18;
    uint128 constant AMOUNT_B = 2_000e18;

    event OrderCreated(
        uint256 indexed id,
        address indexed maker,
        address indexed tokenA,
        address tokenB,
        uint128 amountA,
        uint128 amountB,
        address condition
    );
    event OrderFilled(uint256 indexed id, address indexed taker);
    event OrderCancelled(uint256 indexed id);

    function setUp() public {
        escrow = new ConditionalEscrow();
        tokenA = new MockERC20("TokenA", "A");
        tokenB = new MockERC20("TokenB", "B");
        cond = new MockCondition();
        cond.set(true); // met by default

        tokenA.mint(maker, 1_000_000e18);
        tokenB.mint(taker, 1_000_000e18);
        vm.prank(maker);
        tokenA.approve(address(escrow), type(uint256).max);
        vm.prank(taker);
        tokenB.approve(address(escrow), type(uint256).max);
    }

    function _create() internal returns (uint256 id) {
        vm.prank(maker);
        id = escrow.create(address(tokenA), address(tokenB), AMOUNT_A, AMOUNT_B, address(cond));
    }

    // =====================================================================
    // Transition table. SPEC.md 2.1.
    // =====================================================================

    function test_T_None_fill_RevertsOrderNotOpen() public {
        vm.expectRevert(abi.encodeWithSelector(ConditionalEscrow.OrderNotOpen.selector, 1));
        escrow.fill(1);
    }

    function test_T_None_cancel_RevertsOrderNotOpen() public {
        vm.expectRevert(abi.encodeWithSelector(ConditionalEscrow.OrderNotOpen.selector, 1));
        escrow.cancel(1);
    }

    function test_T_create_IssuesFreshMonotonicId() public {
        uint256 id1 = _create();
        uint256 id2 = _create();
        assertEq(id2, id1 + 1, "ids not monotonic");
        assertTrue(escrow.getOrder(id1).status == ConditionalEscrow.Status.Open);
        assertTrue(escrow.getOrder(id2).status == ConditionalEscrow.Status.Open);
    }

    function test_T_create_EmitsOrderCreatedWithCondition() public {
        vm.expectEmit(true, true, true, true, address(escrow));
        emit OrderCreated(1, maker, address(tokenA), address(tokenB), AMOUNT_A, AMOUNT_B, address(cond));
        _create();
        assertEq(escrow.getOrder(1).condition, address(cond), "condition not stored");
    }

    function test_T_Open_fill_ConditionMet_MovesToFilled() public {
        uint256 id = _create();
        uint256 makerB = tokenB.balanceOf(maker);
        uint256 takerA = tokenA.balanceOf(taker);

        vm.expectEmit(true, true, false, false, address(escrow));
        emit OrderFilled(id, taker);
        vm.prank(taker);
        escrow.fill(id);

        assertTrue(escrow.getOrder(id).status == ConditionalEscrow.Status.Filled);
        assertEq(tokenB.balanceOf(maker), makerB + AMOUNT_B, "maker not paid tokenB");
        assertEq(tokenA.balanceOf(taker), takerA + AMOUNT_A, "taker not paid tokenA");
        assertEq(tokenA.balanceOf(address(escrow)), 0, "escrow not drained");
    }

    function test_T_Open_fill_ConditionNotMet_RevertsConditionNotMet() public {
        uint256 id = _create();
        cond.set(false);
        vm.expectRevert(abi.encodeWithSelector(ConditionalEscrow.ConditionNotMet.selector, id));
        vm.prank(taker);
        escrow.fill(id);
        // Order stays Open and fillable once the condition holds again.
        assertTrue(escrow.getOrder(id).status == ConditionalEscrow.Status.Open);
    }

    function test_T_Open_fill_ConditionReverts_Bubbles() public {
        uint256 id = _create();
        cond.setRevert(true);
        vm.expectRevert(bytes("MockCondition: revert"));
        vm.prank(taker);
        escrow.fill(id);
    }

    function test_fill_SucceedsAfterConditionFlipsToTrue() public {
        uint256 id = _create();
        cond.set(false);
        vm.expectRevert(abi.encodeWithSelector(ConditionalEscrow.ConditionNotMet.selector, id));
        vm.prank(taker);
        escrow.fill(id);

        cond.set(true);
        vm.prank(taker);
        escrow.fill(id);
        assertTrue(escrow.getOrder(id).status == ConditionalEscrow.Status.Filled);
    }

    function test_T_Open_cancel_ByMaker_MovesToCancelled() public {
        uint256 id = _create();
        uint256 makerA = tokenA.balanceOf(maker);

        vm.expectEmit(true, false, false, false, address(escrow));
        emit OrderCancelled(id);
        vm.prank(maker);
        escrow.cancel(id);

        assertTrue(escrow.getOrder(id).status == ConditionalEscrow.Status.Cancelled);
        assertEq(tokenA.balanceOf(maker), makerA + AMOUNT_A, "maker not refunded tokenA");
    }

    function test_T_Open_cancel_ByNonMaker_RevertsNotMaker() public {
        uint256 id = _create();
        vm.expectRevert(abi.encodeWithSelector(ConditionalEscrow.NotMaker.selector, id, other));
        vm.prank(other);
        escrow.cancel(id);
    }

    function test_T_Filled_allCalls_RevertOrderNotOpen() public {
        uint256 id = _create();
        vm.prank(taker);
        escrow.fill(id);
        _assertAbsorbing(id);
    }

    function test_T_Cancelled_allCalls_RevertOrderNotOpen() public {
        uint256 id = _create();
        vm.prank(maker);
        escrow.cancel(id);
        _assertAbsorbing(id);
    }

    function _assertAbsorbing(uint256 id) internal {
        vm.expectRevert(abi.encodeWithSelector(ConditionalEscrow.OrderNotOpen.selector, id));
        vm.prank(taker);
        escrow.fill(id);

        vm.expectRevert(abi.encodeWithSelector(ConditionalEscrow.OrderNotOpen.selector, id));
        vm.prank(maker);
        escrow.cancel(id);
    }

    // =====================================================================
    // create() edge cases. SPEC.md 10.
    // =====================================================================

    function test_create_ZeroAmountA_Reverts() public {
        vm.expectRevert(ConditionalEscrow.ZeroAmount.selector);
        vm.prank(maker);
        escrow.create(address(tokenA), address(tokenB), 0, AMOUNT_B, address(cond));
    }

    function test_create_ZeroAmountB_Reverts() public {
        vm.expectRevert(ConditionalEscrow.ZeroAmount.selector);
        vm.prank(maker);
        escrow.create(address(tokenA), address(tokenB), AMOUNT_A, 0, address(cond));
    }

    function test_create_ZeroTokenA_Reverts() public {
        vm.expectRevert(ConditionalEscrow.ZeroAddress.selector);
        vm.prank(maker);
        escrow.create(address(0), address(tokenB), AMOUNT_A, AMOUNT_B, address(cond));
    }

    function test_create_ZeroTokenB_Reverts() public {
        vm.expectRevert(ConditionalEscrow.ZeroAddress.selector);
        vm.prank(maker);
        escrow.create(address(tokenA), address(0), AMOUNT_A, AMOUNT_B, address(cond));
    }

    function test_create_ZeroCondition_Reverts() public {
        vm.expectRevert(ConditionalEscrow.ZeroAddress.selector);
        vm.prank(maker);
        escrow.create(address(tokenA), address(tokenB), AMOUNT_A, AMOUNT_B, address(0));
    }

    function test_create_FeeOnTransfer_StoresObservedDelta() public {
        FeeOnTransferERC20 fee = new FeeOnTransferERC20("Fee", "FEE", 100); // 1%
        fee.mint(maker, 1_000_000e18);
        vm.prank(maker);
        fee.approve(address(escrow), type(uint256).max);

        vm.prank(maker);
        uint256 id = escrow.create(address(fee), address(tokenB), AMOUNT_A, AMOUNT_B, address(cond));

        uint128 expected = AMOUNT_A - (AMOUNT_A / 100);
        assertEq(escrow.getOrder(id).amountA, expected, "did not store observed delta");
        assertEq(fee.balanceOf(address(escrow)), expected, "escrow holds observed amount");
    }

    function test_create_FullFeeZeroDelta_RevertsZeroAmount() public {
        FeeOnTransferERC20 fee = new FeeOnTransferERC20("Fee", "FEE", 10_000); // 100%
        fee.mint(maker, 1_000_000e18);
        vm.prank(maker);
        fee.approve(address(escrow), type(uint256).max);
        vm.expectRevert(ConditionalEscrow.ZeroAmount.selector);
        vm.prank(maker);
        escrow.create(address(fee), address(tokenB), AMOUNT_A, AMOUNT_B, address(cond));
    }

    function test_create_ReturnsNothingToken_Works() public {
        ReturnsNothingERC20 quiet = new ReturnsNothingERC20("Quiet", "Q");
        quiet.mint(maker, 1_000_000e18);
        vm.prank(maker);
        quiet.approve(address(escrow), type(uint256).max);
        vm.prank(maker);
        uint256 id = escrow.create(address(quiet), address(tokenB), AMOUNT_A, AMOUNT_B, address(cond));
        assertEq(escrow.getOrder(id).amountA, AMOUNT_A);
    }

    function test_create_ReturnsFalseToken_RevertsTransferFailed() public {
        ReturnsFalseERC20 bad = new ReturnsFalseERC20("Bad", "BAD");
        bad.mint(maker, 1_000_000e18);
        vm.prank(maker);
        bad.approve(address(escrow), type(uint256).max);
        vm.expectRevert(
            abi.encodeWithSelector(ConditionalEscrow.TransferFailed.selector, address(bad))
        );
        vm.prank(maker);
        escrow.create(address(bad), address(tokenB), AMOUNT_A, AMOUNT_B, address(cond));
    }

    function test_create_RevertingToken_BubblesRevert() public {
        RevertingERC20 rev = new RevertingERC20("Rev", "REV");
        rev.setRevertOnTransferFrom(true);
        rev.mint(maker, 1_000_000e18);
        vm.prank(maker);
        rev.approve(address(escrow), type(uint256).max);
        vm.expectRevert(bytes("RevertingERC20: transferFrom"));
        vm.prank(maker);
        escrow.create(address(rev), address(tokenB), AMOUNT_A, AMOUNT_B, address(cond));
    }

    function test_create_InflatingToken_OverflowReverts() public {
        InflatingERC20 inf = new InflatingERC20("Inf", "INF");
        inf.mint(maker, 1_000_000e18);
        inf.setBonus(type(uint128).max);
        vm.prank(maker);
        inf.approve(address(escrow), type(uint256).max);
        vm.expectRevert(ConditionalEscrow.AmountOverflow.selector);
        vm.prank(maker);
        escrow.create(address(inf), address(tokenB), AMOUNT_A, AMOUNT_B, address(cond));
    }

    // =====================================================================
    // Reentrancy. CEI writes Filled before the transfers, so a re-entering
    // tokenB hits the status check.
    // =====================================================================

    function test_reentrancy_FillBlockedByStatusWrite() public {
        ReenterConditional evil = new ReenterConditional(escrow);
        evil.mint(taker, 1_000_000e18);
        vm.prank(taker);
        evil.approve(address(escrow), type(uint256).max);

        // Order pays out tokenA (normal), taker pays evil tokenB.
        vm.prank(maker);
        uint256 id = escrow.create(address(tokenA), address(evil), AMOUNT_A, AMOUNT_B, address(cond));

        evil.arm(id);
        vm.prank(taker);
        escrow.fill(id);

        assertTrue(escrow.getOrder(id).status == ConditionalEscrow.Status.Filled);
        assertEq(evil.reentryReverted(), true, "re-entry should have been rejected");
        assertEq(tokenA.balanceOf(taker), AMOUNT_A, "taker paid tokenA exactly once");
    }

    // =====================================================================
    // Value conservation across the lifecycle.
    // =====================================================================

    function testFuzz_conservation_fillSwapsExactly(uint128 amtA, uint128 amtB) public {
        amtA = uint128(bound(amtA, 1, 1_000_000e18));
        amtB = uint128(bound(amtB, 1, 1_000_000e18));

        uint256 makerAStart = tokenA.balanceOf(maker);
        uint256 makerBStart = tokenB.balanceOf(maker);
        uint256 takerAStart = tokenA.balanceOf(taker);
        uint256 takerBStart = tokenB.balanceOf(taker);

        vm.prank(maker);
        uint256 id = escrow.create(address(tokenA), address(tokenB), amtA, amtB, address(cond));
        assertEq(tokenA.balanceOf(maker), makerAStart - amtA);

        vm.prank(taker);
        escrow.fill(id);

        assertEq(tokenA.balanceOf(taker), takerAStart + amtA, "taker gets exactly amountA");
        assertEq(tokenB.balanceOf(maker), makerBStart + amtB, "maker gets exactly amountB");
        assertEq(tokenB.balanceOf(taker), takerBStart - amtB, "taker paid exactly amountB");
        assertEq(tokenA.balanceOf(address(escrow)), 0, "escrow drained");
    }
}

/// @notice A token used as tokenB that re-enters ConditionalEscrow.fill on its transferFrom. Shows
///         CEI blocks the re-entry: the status is already Filled, so the inner call reverts.
contract ReenterConditional is MockERC20Base {
    ConditionalEscrow public escrow;
    uint256 public armedId;
    bool public armedFlag;
    bool public reentryReverted;

    constructor(ConditionalEscrow _escrow) MockERC20Base("Evil", "EVIL") {
        escrow = _escrow;
    }

    function arm(uint256 id) external {
        armedId = id;
        armedFlag = true;
    }

    function transfer(address to, uint256 amount) public returns (bool) {
        _transfer(msg.sender, to, amount);
        return true;
    }

    function transferFrom(address from, address to, uint256 amount) public returns (bool) {
        if (armedFlag) {
            armedFlag = false; // one probe
            try escrow.fill(armedId) {
                reentryReverted = false;
            } catch {
                reentryReverted = true;
            }
        }
        _spendAllowance(from, msg.sender, amount);
        _transfer(from, to, amount);
        return true;
    }
}
