// SPDX-License-Identifier: MIT
pragma solidity 0.8.36;

import {Test} from "forge-std/Test.sol";
import {ArbitratedEscrow, IArbitrator} from "../contract/ArbitratedEscrow.sol";
import {MockERC20Base} from "./mocks/MockERC20Base.sol";
import {MockERC20} from "./mocks/MockERC20.sol";
import {ReturnsNothingERC20} from "./mocks/ReturnsNothingERC20.sol";
import {FeeOnTransferERC20} from "./mocks/FeeOnTransferERC20.sol";
import {InflatingERC20} from "./mocks/InflatingERC20.sol";
import {RevertingERC20} from "./mocks/RevertingERC20.sol";
import {ReturnsFalseERC20} from "./mocks/ReturnsFalseERC20.sol";
import {MockArbitrator} from "./mocks/MockArbitrator.sol";
import {MockCompliance} from "./mocks/MockCompliance.sol";

/// @title ArbitratedEscrowTest
/// @notice Transition table, dispute and timeout paths, the compliance gate, edge cases,
///         reentrancy, and value conservation for the institutional variant. SPEC.md 2.1 and 10.
contract ArbitratedEscrowTest is Test {
    ArbitratedEscrow escrow;
    MockERC20 token;
    MockArbitrator arb;

    address payer = makeAddr("payer");
    address payee = makeAddr("payee");
    address other = makeAddr("other");

    uint64 deadline;
    uint128[] ms; // milestones: [300, 700] = 1000 total

    function setUp() public {
        escrow = new ArbitratedEscrow();
        token = new MockERC20("Standard", "STD");
        arb = new MockArbitrator(0.01 ether);
        deadline = uint64(block.timestamp + 7 days);
        token.mint(payer, 1_000_000e18);
        vm.prank(payer);
        token.approve(address(escrow), type(uint256).max);

        ms.push(300e18);
        ms.push(700e18);
    }

    function _open() internal returns (uint256 id) {
        ArbitratedEscrow.OpenParams memory p = ArbitratedEscrow.OpenParams({
            payee: payee,
            token: address(token),
            arbitrator: address(arb),
            compliance: address(0),
            milestones: ms,
            deadline: deadline
        });
        vm.prank(payer);
        id = escrow.open(p);
    }

    function _params() internal view returns (ArbitratedEscrow.OpenParams memory p) {
        p = ArbitratedEscrow.OpenParams({
            payee: payee,
            token: address(token),
            arbitrator: address(arb),
            compliance: address(0),
            milestones: ms,
            deadline: deadline
        });
    }

    // =====================================================================
    // Open
    // =====================================================================

    function test_open_StoresAgreementAndEscrowsTotal() public {
        uint256 id = _open();
        ArbitratedEscrow.Agreement memory a = escrow.getAgreement(id);
        assertEq(a.payer, payer);
        assertEq(a.payee, payee);
        assertEq(uint256(a.total), 1000e18);
        assertEq(uint256(a.released), 0);
        assertTrue(a.status == ArbitratedEscrow.Status.Active);
        assertEq(escrow.milestoneCount(id), 2);
        assertEq(token.balanceOf(address(escrow)), 1000e18);
    }

    function test_open_NoMilestones_Reverts() public {
        ArbitratedEscrow.OpenParams memory p = _params();
        p.milestones = new uint128[](0);
        vm.expectRevert(ArbitratedEscrow.NoMilestones.selector);
        vm.prank(payer);
        escrow.open(p);
    }

    function test_open_ZeroMilestoneAmount_Reverts() public {
        ArbitratedEscrow.OpenParams memory p = _params();
        p.milestones = new uint128[](2);
        p.milestones[0] = 100e18;
        p.milestones[1] = 0;
        vm.expectRevert(ArbitratedEscrow.ZeroAmount.selector);
        vm.prank(payer);
        escrow.open(p);
    }

    function test_open_ZeroPayee_Reverts() public {
        ArbitratedEscrow.OpenParams memory p = _params();
        p.payee = address(0);
        vm.expectRevert(ArbitratedEscrow.ZeroAddress.selector);
        vm.prank(payer);
        escrow.open(p);
    }

    function test_open_ZeroArbitrator_Reverts() public {
        ArbitratedEscrow.OpenParams memory p = _params();
        p.arbitrator = address(0);
        vm.expectRevert(ArbitratedEscrow.ZeroAddress.selector);
        vm.prank(payer);
        escrow.open(p);
    }

    function test_open_DeadlineNotInFuture_Reverts() public {
        ArbitratedEscrow.OpenParams memory p = _params();
        p.deadline = uint64(block.timestamp);
        vm.expectRevert(ArbitratedEscrow.DeadlineNotInFuture.selector);
        vm.prank(payer);
        escrow.open(p);
    }

    function test_open_SumOverflow_Reverts() public {
        ArbitratedEscrow.OpenParams memory p = _params();
        p.milestones = new uint128[](2);
        p.milestones[0] = type(uint128).max;
        p.milestones[1] = 1;
        vm.expectRevert(ArbitratedEscrow.AmountOverflow.selector);
        vm.prank(payer);
        escrow.open(p);
    }

    function test_open_ComplianceGate_BlocksAndAllows() public {
        MockCompliance comp = new MockCompliance();
        ArbitratedEscrow.OpenParams memory p = _params();
        p.compliance = address(comp);

        // Neither party allowed: blocked.
        vm.expectRevert(abi.encodeWithSelector(ArbitratedEscrow.NotCompliant.selector, payer, payee));
        vm.prank(payer);
        escrow.open(p);

        // Allow both: succeeds.
        comp.setAllowed(payer, true);
        comp.setAllowed(payee, true);
        vm.prank(payer);
        uint256 id = escrow.open(p);
        assertTrue(escrow.getAgreement(id).status == ArbitratedEscrow.Status.Active);
    }

    function test_open_FeeOnTransfer_ScalesMilestonesToObserved() public {
        FeeOnTransferERC20 fee = new FeeOnTransferERC20("Fee", "FEE", 100); // 1%
        fee.mint(payer, 1_000_000e18);
        vm.prank(payer);
        fee.approve(address(escrow), type(uint256).max);

        ArbitratedEscrow.OpenParams memory p = _params();
        p.token = address(fee);
        vm.prank(payer);
        uint256 id = escrow.open(p);

        ArbitratedEscrow.Agreement memory a = escrow.getAgreement(id);
        uint256 observed = 1000e18 - (1000e18 / 100); // 99%
        assertEq(uint256(a.total), observed, "total should be observed delta");
        // Milestone sum equals the observed total, no value invented.
        assertEq(uint256(a.milestones[0]) + uint256(a.milestones[1]), observed, "sum != observed");
        assertEq(fee.balanceOf(address(escrow)), observed);
    }

    function test_open_ReturnsFalseToken_RevertsTransferFailed() public {
        ReturnsFalseERC20 bad = new ReturnsFalseERC20("Bad", "BAD");
        bad.mint(payer, 1_000_000e18);
        vm.prank(payer);
        bad.approve(address(escrow), type(uint256).max);
        ArbitratedEscrow.OpenParams memory p = _params();
        p.token = address(bad);
        vm.expectRevert(abi.encodeWithSelector(ArbitratedEscrow.TransferFailed.selector, address(bad)));
        vm.prank(payer);
        escrow.open(p);
    }

    function test_open_RevertingToken_BubblesRevert() public {
        RevertingERC20 rev = new RevertingERC20("Rev", "REV");
        rev.setRevertOnTransferFrom(true);
        rev.mint(payer, 1_000_000e18);
        vm.prank(payer);
        rev.approve(address(escrow), type(uint256).max);
        ArbitratedEscrow.OpenParams memory p = _params();
        p.token = address(rev);
        vm.expectRevert(bytes("RevertingERC20: transferFrom"));
        vm.prank(payer);
        escrow.open(p);
    }

    function test_dispute_NotFunded_Reverts() public {
        vm.deal(payer, 1 ether);
        vm.expectRevert(abi.encodeWithSelector(ArbitratedEscrow.NotFunded.selector, 1));
        vm.prank(payer);
        escrow.dispute{value: 0.01 ether}(1);
    }

    function test_open_ReturnsNothingToken_Works() public {
        ReturnsNothingERC20 quiet = new ReturnsNothingERC20("Quiet", "Q");
        quiet.mint(payer, 1_000_000e18);
        vm.prank(payer);
        quiet.approve(address(escrow), type(uint256).max);
        ArbitratedEscrow.OpenParams memory p = _params();
        p.token = address(quiet);
        vm.prank(payer);
        uint256 id = escrow.open(p);
        assertEq(uint256(escrow.getAgreement(id).total), 1000e18);
    }

    function test_open_FullFeeZeroDelta_RevertsZeroAmount() public {
        FeeOnTransferERC20 fee = new FeeOnTransferERC20("Fee", "FEE", 10_000); // 100% fee
        fee.mint(payer, 1_000_000e18);
        vm.prank(payer);
        fee.approve(address(escrow), type(uint256).max);
        ArbitratedEscrow.OpenParams memory p = _params();
        p.token = address(fee);
        vm.expectRevert(ArbitratedEscrow.ZeroAmount.selector);
        vm.prank(payer);
        escrow.open(p);
    }

    function test_open_InflatingToken_OverflowReverts() public {
        InflatingERC20 inf = new InflatingERC20("Inf", "INF");
        inf.mint(payer, 1_000_000e18);
        inf.setBonus(type(uint128).max); // observed delta exceeds uint128
        vm.prank(payer);
        inf.approve(address(escrow), type(uint256).max);
        ArbitratedEscrow.OpenParams memory p = _params();
        p.token = address(inf);
        vm.expectRevert(ArbitratedEscrow.AmountOverflow.selector);
        vm.prank(payer);
        escrow.open(p);
    }

    // =====================================================================
    // Release (staged)
    // =====================================================================

    function test_release_MilestonesInOrderThenResolved() public {
        uint256 id = _open();

        vm.prank(payer);
        escrow.releaseNext(id);
        assertEq(token.balanceOf(payee), 300e18, "first milestone");
        ArbitratedEscrow.Agreement memory a1 = escrow.getAgreement(id);
        assertEq(uint256(a1.released), 300e18);
        assertTrue(a1.status == ArbitratedEscrow.Status.Active);

        vm.prank(payer);
        escrow.releaseNext(id);
        assertEq(token.balanceOf(payee), 1000e18, "second milestone completes");
        ArbitratedEscrow.Agreement memory a2 = escrow.getAgreement(id);
        assertEq(uint256(a2.released), 1000e18);
        assertTrue(a2.status == ArbitratedEscrow.Status.Resolved);
        assertEq(token.balanceOf(address(escrow)), 0, "escrow drained");
    }

    function test_release_ByNonPayer_Reverts() public {
        uint256 id = _open();
        vm.expectRevert(abi.encodeWithSelector(ArbitratedEscrow.NotPayer.selector, id, other));
        vm.prank(other);
        escrow.releaseNext(id);
    }

    function test_release_None_RevertsNotFunded() public {
        vm.expectRevert(abi.encodeWithSelector(ArbitratedEscrow.NotFunded.selector, 1));
        vm.prank(payer);
        escrow.releaseNext(1);
    }

    function test_release_AfterResolved_RevertsNotActive() public {
        uint256 id = _open();
        vm.prank(payer);
        escrow.releaseNext(id);
        vm.prank(payer);
        escrow.releaseNext(id); // resolves
        vm.expectRevert(abi.encodeWithSelector(ArbitratedEscrow.NotActive.selector, id));
        vm.prank(payer);
        escrow.releaseNext(id);
    }

    // =====================================================================
    // Timeout claim (payee)
    // =====================================================================

    function test_claimRemainder_AfterDeadlinePaysPayee() public {
        uint256 id = _open();
        vm.prank(payer);
        escrow.releaseNext(id); // 300 released, 700 remains

        vm.warp(deadline);
        escrow.claimRemainder(id); // anyone
        assertEq(token.balanceOf(payee), 1000e18, "payee gets released + remainder");
        assertTrue(escrow.getAgreement(id).status == ArbitratedEscrow.Status.Resolved);
    }

    function test_claimRemainder_BeforeDeadline_Reverts() public {
        uint256 id = _open();
        vm.expectRevert(abi.encodeWithSelector(ArbitratedEscrow.BeforeDeadline.selector, id));
        escrow.claimRemainder(id);
    }

    function test_claimRemainder_NotFunded_Reverts() public {
        vm.warp(deadline);
        vm.expectRevert(abi.encodeWithSelector(ArbitratedEscrow.NotFunded.selector, 1));
        escrow.claimRemainder(1);
    }

    // =====================================================================
    // Dispute and ruling (ERC-792)
    // =====================================================================

    function test_dispute_ByPayee_ThenRulePayee() public {
        uint256 id = _open();
        vm.deal(payee, 1 ether);
        vm.prank(payee);
        escrow.dispute{value: 0.01 ether}(id);

        ArbitratedEscrow.Agreement memory a = escrow.getAgreement(id);
        assertTrue(a.status == ArbitratedEscrow.Status.Disputed);
        assertEq(address(arb).balance, 0.01 ether, "arbitrator got fee");

        arb.giveRuling(a.disputeID, 1); // pay payee
        assertEq(token.balanceOf(payee), 1000e18, "payee gets full remainder");
        assertTrue(escrow.getAgreement(id).status == ArbitratedEscrow.Status.Resolved);
    }

    function test_dispute_ByPayer_ThenRulePayer() public {
        uint256 id = _open();
        vm.deal(payer, 1 ether);
        vm.prank(payer);
        escrow.dispute{value: 0.01 ether}(id);

        uint256 disputeID = escrow.getAgreement(id).disputeID;
        arb.giveRuling(disputeID, 2); // refund payer
        assertEq(token.balanceOf(payer), 1_000_000e18, "payer made whole");
        assertTrue(escrow.getAgreement(id).status == ArbitratedEscrow.Status.Resolved);
    }

    function test_rule_RefuseToArbitrate_RefundsPayer() public {
        uint256 id = _open();
        vm.deal(payer, 1 ether);
        vm.prank(payer);
        escrow.dispute{value: 0.01 ether}(id);
        uint256 disputeID = escrow.getAgreement(id).disputeID;
        arb.giveRuling(disputeID, 0); // refuse: refund payer
        assertEq(token.balanceOf(payer), 1_000_000e18);
    }

    function test_dispute_AfterPartialRelease_ArbitratesRemainderOnly() public {
        uint256 id = _open();
        vm.prank(payer);
        escrow.releaseNext(id); // 300 to payee, 700 remains
        vm.deal(payer, 1 ether);
        vm.prank(payer);
        escrow.dispute{value: 0.01 ether}(id);
        uint256 disputeID = escrow.getAgreement(id).disputeID;
        arb.giveRuling(disputeID, 2); // refund payer the remainder
        assertEq(token.balanceOf(payee), 300e18, "payee keeps released milestone");
        assertEq(token.balanceOf(payer), 1_000_000e18 - 300e18, "payer refunded remainder");
    }

    function test_dispute_ByNonParty_Reverts() public {
        uint256 id = _open();
        vm.deal(other, 1 ether);
        vm.expectRevert(abi.encodeWithSelector(ArbitratedEscrow.NotParty.selector, id, other));
        vm.prank(other);
        escrow.dispute{value: 0.01 ether}(id);
    }

    function test_dispute_NotActive_Reverts() public {
        uint256 id = _open();
        vm.deal(payer, 1 ether);
        vm.prank(payer);
        escrow.dispute{value: 0.01 ether}(id);
        // Already Disputed.
        vm.expectRevert(abi.encodeWithSelector(ArbitratedEscrow.NotActive.selector, id));
        vm.prank(payer);
        escrow.dispute{value: 0.01 ether}(id);
    }

    function test_dispute_InsufficientFee_Reverts() public {
        uint256 id = _open();
        vm.deal(payer, 1 ether);
        vm.expectRevert(bytes("MockArbitrator: fee"));
        vm.prank(payer);
        escrow.dispute{value: 0.001 ether}(id);
    }

    function test_rule_ByNonArbitrator_Reverts() public {
        uint256 id = _open();
        vm.deal(payer, 1 ether);
        vm.prank(payer);
        escrow.dispute{value: 0.01 ether}(id);
        uint256 disputeID = escrow.getAgreement(id).disputeID;
        vm.expectRevert(abi.encodeWithSelector(ArbitratedEscrow.NotArbitrator.selector, id, other));
        vm.prank(other);
        escrow.rule(disputeID, 1);
    }

    function test_rule_InvalidRuling_Reverts() public {
        uint256 id = _open();
        vm.deal(payer, 1 ether);
        vm.prank(payer);
        escrow.dispute{value: 0.01 ether}(id);
        uint256 disputeID = escrow.getAgreement(id).disputeID;
        // Ruling 3 is out of range for a 2-choice dispute. The arbitrator forwards it; the escrow
        // rejects it.
        vm.expectRevert(abi.encodeWithSelector(ArbitratedEscrow.InvalidRuling.selector, 3));
        arb.giveRuling(disputeID, 3);
    }

    function test_rule_NotDisputed_Reverts() public {
        // A bogus dispute id maps to agreement 0 (status None), which is not Disputed.
        vm.expectRevert(abi.encodeWithSelector(ArbitratedEscrow.NotDisputed.selector, 0));
        vm.prank(address(arb));
        escrow.rule(999, 1);
    }

    // =====================================================================
    // Dispute timeout (arbitrator silent)
    // =====================================================================

    function test_timeoutDispute_AfterTimeoutRefundsPayer() public {
        uint256 id = _open();
        vm.deal(payee, 1 ether);
        vm.prank(payee);
        escrow.dispute{value: 0.01 ether}(id);

        vm.warp(block.timestamp + escrow.DISPUTE_TIMEOUT());
        escrow.timeoutDispute(id); // anyone
        assertEq(token.balanceOf(payer), 1_000_000e18, "payer reclaims on arbitrator silence");
        assertTrue(escrow.getAgreement(id).status == ArbitratedEscrow.Status.Resolved);
    }

    function test_timeoutDispute_BeforeTimeout_Reverts() public {
        uint256 id = _open();
        vm.deal(payee, 1 ether);
        vm.prank(payee);
        escrow.dispute{value: 0.01 ether}(id);
        vm.expectRevert(abi.encodeWithSelector(ArbitratedEscrow.BeforeDeadline.selector, id));
        escrow.timeoutDispute(id);
    }

    function test_timeoutDispute_NotDisputed_Reverts() public {
        uint256 id = _open();
        vm.expectRevert(abi.encodeWithSelector(ArbitratedEscrow.NotDisputed.selector, id));
        escrow.timeoutDispute(id);
    }

    // =====================================================================
    // Reentrancy
    // =====================================================================

    function test_reentrancy_ClaimBlockedByStatusWrite() public {
        ReenterArb evil = new ReenterArb(escrow);
        evil.mint(payer, 1_000_000e18);
        vm.prank(payer);
        evil.approve(address(escrow), type(uint256).max);

        uint128[] memory m = new uint128[](1);
        m[0] = 1000e18;
        ArbitratedEscrow.OpenParams memory p = ArbitratedEscrow.OpenParams({
            payee: payee,
            token: address(evil),
            arbitrator: address(arb),
            compliance: address(0),
            milestones: m,
            deadline: deadline
        });
        vm.prank(payer);
        uint256 id = escrow.open(p);

        vm.warp(deadline);
        evil.arm(id);
        escrow.claimRemainder(id);

        assertTrue(escrow.getAgreement(id).status == ArbitratedEscrow.Status.Resolved);
        assertTrue(evil.reentryReverted(), "re-entry should have been rejected");
        assertEq(evil.balanceOf(payee), 1000e18, "payee paid exactly once");
    }

    // =====================================================================
    // Value conservation
    // =====================================================================

    function testFuzz_conservation_disputeRulingConserves(uint128 m0, uint128 m1, uint256 ruling)
        public
    {
        m0 = uint128(bound(m0, 1, 500_000e18));
        m1 = uint128(bound(m1, 1, 500_000e18));
        ruling = bound(ruling, 0, 2);

        uint128[] memory m = new uint128[](2);
        m[0] = m0;
        m[1] = m1;
        ArbitratedEscrow.OpenParams memory p = _params();
        p.milestones = m;

        uint256 payerStart = token.balanceOf(payer);
        vm.prank(payer);
        uint256 id = escrow.open(p);
        uint256 total = uint256(m0) + uint256(m1);

        vm.deal(payer, 1 ether);
        vm.prank(payer);
        escrow.dispute{value: 0.01 ether}(id);
        uint256 disputeID = escrow.getAgreement(id).disputeID;
        arb.giveRuling(disputeID, ruling);

        if (ruling == 1) {
            assertEq(token.balanceOf(payee), total, "payee gets total");
            assertEq(token.balanceOf(payer), payerStart - total);
        } else {
            assertEq(token.balanceOf(payer), payerStart, "payer made whole");
            assertEq(token.balanceOf(payee), 0);
        }
        assertEq(token.balanceOf(address(escrow)), 0, "escrow drained");
    }
}

/// @notice A token that re-enters claimRemainder on its payout. CEI must block it.
contract ReenterArb is MockERC20Base {
    ArbitratedEscrow public escrow;
    uint256 public armedId;
    bool public armedFlag;
    bool public reentryReverted;

    constructor(ArbitratedEscrow _escrow) MockERC20Base("Evil", "EVIL") {
        escrow = _escrow;
    }

    function arm(uint256 id) external {
        armedId = id;
        armedFlag = true;
    }

    function transfer(address to, uint256 amount) public returns (bool) {
        if (armedFlag) {
            armedFlag = false;
            try escrow.claimRemainder(armedId) {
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
