// SPDX-License-Identifier: MIT
pragma solidity 0.8.36;

import {Test} from "forge-std/Test.sol";
import {DepositEscrow, IERC20} from "../contract/DepositEscrow.sol";
import {MockERC20Base} from "./mocks/MockERC20Base.sol";
import {MockERC20} from "./mocks/MockERC20.sol";
import {ReturnsNothingERC20} from "./mocks/ReturnsNothingERC20.sol";
import {ReturnsFalseERC20} from "./mocks/ReturnsFalseERC20.sol";
import {RevertingERC20} from "./mocks/RevertingERC20.sol";
import {FeeOnTransferERC20} from "./mocks/FeeOnTransferERC20.sol";
import {InflatingERC20} from "./mocks/InflatingERC20.sol";

/// @title DepositEscrowTest
/// @notice Transition table, named edge cases, reentrancy, and value conservation for the simple
///         deposit-release variant. SPEC.md sections 2.1 and 10.
contract DepositEscrowTest is Test {
    DepositEscrow escrow;
    MockERC20 token;

    address payer = makeAddr("payer");
    address payee = makeAddr("payee");
    address other = makeAddr("other");

    uint128 constant AMOUNT = 1_000e18;
    uint64 deadline;

    event AgreementOpened(
        uint256 indexed id,
        address indexed payer,
        address indexed payee,
        address token,
        uint128 amount,
        uint64 deadline
    );
    event AgreementReleased(uint256 indexed id, address indexed payee);
    event AgreementRefunded(uint256 indexed id, address indexed payer);
    event AgreementClaimed(uint256 indexed id, address indexed payee);

    function setUp() public {
        escrow = new DepositEscrow();
        token = new MockERC20("Standard", "STD");
        deadline = uint64(block.timestamp + 7 days);
        token.mint(payer, 1_000_000e18);
        vm.prank(payer);
        token.approve(address(escrow), type(uint256).max);
    }

    function _open() internal returns (uint256 id) {
        vm.prank(payer);
        id = escrow.open(payee, address(token), AMOUNT, deadline);
    }

    // =====================================================================
    // Transition table. SPEC.md 2.1.
    // =====================================================================

    function test_T_None_release_RevertsNotFunded() public {
        vm.expectRevert(abi.encodeWithSelector(DepositEscrow.NotFunded.selector, 1));
        escrow.release(1);
    }

    function test_T_None_refund_RevertsNotFunded() public {
        vm.expectRevert(abi.encodeWithSelector(DepositEscrow.NotFunded.selector, 1));
        escrow.refund(1);
    }

    function test_T_None_claim_RevertsNotFunded() public {
        vm.expectRevert(abi.encodeWithSelector(DepositEscrow.NotFunded.selector, 1));
        escrow.claim(1);
    }

    function test_T_Funded_open_IssuesFreshId() public {
        uint256 id1 = _open();
        uint256 id2 = _open();
        assertEq(id2, id1 + 1, "ids not monotonic");
        assertTrue(escrow.getAgreement(id1).status == DepositEscrow.Status.Funded);
        assertTrue(escrow.getAgreement(id2).status == DepositEscrow.Status.Funded);
    }

    function test_T_Funded_release_ByPayer_MovesToReleased() public {
        uint256 id = _open();
        uint256 payeeBefore = token.balanceOf(payee);

        vm.expectEmit(true, true, false, false, address(escrow));
        emit AgreementReleased(id, payee);
        vm.prank(payer);
        escrow.release(id);

        assertTrue(escrow.getAgreement(id).status == DepositEscrow.Status.Released);
        assertEq(token.balanceOf(payee), payeeBefore + AMOUNT, "payee not paid");
    }

    function test_T_Funded_release_ByNonPayer_RevertsNotPayer() public {
        uint256 id = _open();
        vm.expectRevert(abi.encodeWithSelector(DepositEscrow.NotPayer.selector, id, other));
        vm.prank(other);
        escrow.release(id);
    }

    function test_T_Funded_refund_ByPayerBeforeDeadline_MovesToRefunded() public {
        uint256 id = _open();
        uint256 payerBefore = token.balanceOf(payer);

        vm.expectEmit(true, true, false, false, address(escrow));
        emit AgreementRefunded(id, payer);
        vm.prank(payer);
        escrow.refund(id);

        assertTrue(escrow.getAgreement(id).status == DepositEscrow.Status.Refunded);
        assertEq(token.balanceOf(payer), payerBefore + AMOUNT, "payer not refunded");
    }

    function test_T_Funded_refund_ByPayerAfterDeadline_RevertsAfterDeadline() public {
        uint256 id = _open();
        vm.warp(deadline);
        vm.expectRevert(abi.encodeWithSelector(DepositEscrow.AfterDeadline.selector, id));
        vm.prank(payer);
        escrow.refund(id);
    }

    function test_T_Funded_refund_ByNonPayer_RevertsNotPayer() public {
        uint256 id = _open();
        vm.expectRevert(abi.encodeWithSelector(DepositEscrow.NotPayer.selector, id, other));
        vm.prank(other);
        escrow.refund(id);
    }

    function test_T_Funded_claim_BeforeDeadline_RevertsBeforeDeadline() public {
        uint256 id = _open();
        vm.expectRevert(abi.encodeWithSelector(DepositEscrow.BeforeDeadline.selector, id));
        escrow.claim(id);
    }

    function test_T_Funded_claim_AfterDeadlineByAnyone_MovesToReleased() public {
        uint256 id = _open();
        vm.warp(deadline);
        uint256 payeeBefore = token.balanceOf(payee);

        vm.expectEmit(true, true, false, false, address(escrow));
        emit AgreementClaimed(id, payee);
        vm.prank(other); // anyone
        escrow.claim(id);

        assertTrue(escrow.getAgreement(id).status == DepositEscrow.Status.Released);
        assertEq(token.balanceOf(payee), payeeBefore + AMOUNT, "payee not paid on claim");
    }

    function test_T_Funded_release_ByPayerAfterDeadline_StillWorks() public {
        uint256 id = _open();
        vm.warp(deadline + 1);
        vm.prank(payer);
        escrow.release(id);
        assertTrue(escrow.getAgreement(id).status == DepositEscrow.Status.Released);
        assertEq(token.balanceOf(payee), AMOUNT, "late release should still pay payee");
    }

    function test_T_Released_allCalls_RevertNotFunded() public {
        uint256 id = _open();
        vm.prank(payer);
        escrow.release(id);
        _assertAbsorbing(id);
    }

    function test_T_Refunded_allCalls_RevertNotFunded() public {
        uint256 id = _open();
        vm.prank(payer);
        escrow.refund(id);
        _assertAbsorbing(id);
    }

    function _assertAbsorbing(uint256 id) internal {
        vm.expectRevert(abi.encodeWithSelector(DepositEscrow.NotFunded.selector, id));
        vm.prank(payer);
        escrow.release(id);

        vm.expectRevert(abi.encodeWithSelector(DepositEscrow.NotFunded.selector, id));
        vm.prank(payer);
        escrow.refund(id);

        vm.warp(deadline + 1);
        vm.expectRevert(abi.encodeWithSelector(DepositEscrow.NotFunded.selector, id));
        escrow.claim(id);
    }

    // =====================================================================
    // open() edge cases. SPEC.md 10.
    // =====================================================================

    function test_open_ZeroAmount_Reverts() public {
        vm.expectRevert(DepositEscrow.ZeroAmount.selector);
        vm.prank(payer);
        escrow.open(payee, address(token), 0, deadline);
    }

    function test_open_ZeroPayee_Reverts() public {
        vm.expectRevert(DepositEscrow.ZeroAddress.selector);
        vm.prank(payer);
        escrow.open(address(0), address(token), AMOUNT, deadline);
    }

    function test_open_ZeroToken_Reverts() public {
        vm.expectRevert(DepositEscrow.ZeroAddress.selector);
        vm.prank(payer);
        escrow.open(payee, address(0), AMOUNT, deadline);
    }

    function test_open_DeadlineNotInFuture_Reverts() public {
        vm.expectRevert(DepositEscrow.DeadlineNotInFuture.selector);
        vm.prank(payer);
        escrow.open(payee, address(token), AMOUNT, uint64(block.timestamp));
    }

    function test_open_FeeOnTransfer_StoresObservedDelta() public {
        FeeOnTransferERC20 fee = new FeeOnTransferERC20("Fee", "FEE", 100); // 1%
        fee.mint(payer, 1_000_000e18);
        vm.prank(payer);
        fee.approve(address(escrow), type(uint256).max);

        vm.prank(payer);
        uint256 id = escrow.open(payee, address(fee), AMOUNT, deadline);

        // 1% fee: only 99% arrives, and the stored amount is the observed 99%.
        uint128 expected = AMOUNT - (AMOUNT / 100);
        assertEq(escrow.getAgreement(id).amount, expected, "did not store observed delta");
        assertEq(fee.balanceOf(address(escrow)), expected, "escrow holds observed amount");
    }

    function test_open_FullFeeZeroDelta_RevertsZeroAmount() public {
        FeeOnTransferERC20 fee = new FeeOnTransferERC20("Fee", "FEE", 10_000); // 100% fee
        fee.mint(payer, 1_000_000e18);
        vm.prank(payer);
        fee.approve(address(escrow), type(uint256).max);
        // Nothing arrives, so the observed delta is zero and open must reject it.
        vm.expectRevert(DepositEscrow.ZeroAmount.selector);
        vm.prank(payer);
        escrow.open(payee, address(fee), AMOUNT, deadline);
    }

    function test_open_ReturnsNothingToken_Works() public {
        ReturnsNothingERC20 quiet = new ReturnsNothingERC20("Quiet", "Q");
        quiet.mint(payer, 1_000_000e18);
        vm.prank(payer);
        quiet.approve(address(escrow), type(uint256).max);
        vm.prank(payer);
        uint256 id = escrow.open(payee, address(quiet), AMOUNT, deadline);
        assertEq(escrow.getAgreement(id).amount, AMOUNT);
    }

    function test_open_ReturnsFalseToken_RevertsTransferFailed() public {
        ReturnsFalseERC20 bad = new ReturnsFalseERC20("Bad", "BAD");
        bad.mint(payer, 1_000_000e18);
        vm.prank(payer);
        bad.approve(address(escrow), type(uint256).max);
        vm.expectRevert(abi.encodeWithSelector(DepositEscrow.TransferFailed.selector, address(bad)));
        vm.prank(payer);
        escrow.open(payee, address(bad), AMOUNT, deadline);
    }

    function test_open_RevertingToken_BubblesRevert() public {
        RevertingERC20 rev = new RevertingERC20("Rev", "REV");
        rev.setRevertOnTransferFrom(true);
        rev.mint(payer, 1_000_000e18);
        vm.prank(payer);
        rev.approve(address(escrow), type(uint256).max);
        vm.expectRevert(bytes("RevertingERC20: transferFrom"));
        vm.prank(payer);
        escrow.open(payee, address(rev), AMOUNT, deadline);
    }

    function test_open_InflatingToken_OverflowReverts() public {
        InflatingERC20 inf = new InflatingERC20("Inf", "INF");
        inf.mint(payer, 1_000_000e18);
        inf.setBonus(type(uint128).max); // received delta exceeds uint128
        vm.prank(payer);
        inf.approve(address(escrow), type(uint256).max);
        // The token inflates the received amount beyond uint128, which open must reject.
        vm.expectRevert(DepositEscrow.AmountOverflow.selector);
        vm.prank(payer);
        escrow.open(payee, address(inf), AMOUNT, deadline);
    }

    // =====================================================================
    // Reentrancy. CEI makes a re-entering token hit the status check.
    // =====================================================================

    function test_reentrancy_ReleaseBlockedByStatusWrite() public {
        ReenterDeposit evil = new ReenterDeposit(escrow);
        evil.mint(payer, 1_000_000e18);
        vm.prank(payer);
        evil.approve(address(escrow), type(uint256).max);
        vm.prank(payer);
        uint256 id = escrow.open(payee, address(evil), AMOUNT, deadline);

        // Arm the token to re-enter release(id) on its next transfer (the payout).
        evil.arm(id);

        // release triggers the payout transfer, which re-enters release(id); CEI means status is
        // already Released, so the inner call reverts NotFunded and is swallowed by the token.
        vm.prank(payer);
        escrow.release(id);

        assertTrue(escrow.getAgreement(id).status == DepositEscrow.Status.Released);
        assertEq(evil.reentryReverted(), true, "re-entry should have been rejected");
        // Payee paid exactly once.
        assertEq(evil.balanceOf(payee), AMOUNT);
    }

    // =====================================================================
    // Value conservation across the lifecycle.
    // =====================================================================

    function testFuzz_conservation_releasePaysPayeeExactly(uint128 amount, uint64 dl) public {
        amount = uint128(bound(amount, 1, 1_000_000e18));
        dl = uint64(bound(dl, block.timestamp + 1, block.timestamp + 3650 days));

        uint256 payerStart = token.balanceOf(payer);
        uint256 payeeStart = token.balanceOf(payee);
        uint256 escrowStart = token.balanceOf(address(escrow));

        vm.prank(payer);
        uint256 id = escrow.open(payee, address(token), amount, dl);
        assertEq(token.balanceOf(address(escrow)), escrowStart + amount);
        assertEq(token.balanceOf(payer), payerStart - amount);

        vm.prank(payer);
        escrow.release(id);
        assertEq(token.balanceOf(payee), payeeStart + amount, "payee gets exactly amount");
        assertEq(token.balanceOf(address(escrow)), escrowStart, "escrow drained back to start");
    }
}

/// @notice A token that re-enters DepositEscrow.release on its payout transfer. Used to show CEI
///         blocks the re-entry. Mirrors the base escrow's reentrancy test tool, scoped to this
///         contract's entry points.
contract ReenterDeposit is MockERC20Base {
    DepositEscrow public escrow;
    uint256 public armedId;
    bool public armedFlag;
    bool public reentryReverted;

    constructor(DepositEscrow _escrow) MockERC20Base("Evil", "EVIL") {
        escrow = _escrow;
    }

    function arm(uint256 id) external {
        armedId = id;
        armedFlag = true;
    }

    function transfer(address to, uint256 amount) public returns (bool) {
        if (armedFlag) {
            armedFlag = false; // one probe
            try escrow.release(armedId) {
                reentryReverted = false;
            } catch {
                reentryReverted = true;
            }
        }
        _transfer(msg.sender, to, amount);
        return true;
    }

    function transferFrom(address from, address to, uint256 amount) public returns (bool) {
        _spendAllowance(from, msg.sender, amount);
        _transfer(from, to, amount);
        return true;
    }
}
