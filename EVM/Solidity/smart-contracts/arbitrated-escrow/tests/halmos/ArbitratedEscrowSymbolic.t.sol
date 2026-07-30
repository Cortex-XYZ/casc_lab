// SPDX-License-Identifier: MIT
pragma solidity 0.8.36;

import {Test} from "forge-std/Test.sol";
import {ArbitratedEscrow} from "../../contract/ArbitratedEscrow.sol";
import {MockERC20} from "../mocks/MockERC20.sol";
import {MockArbitrator} from "../mocks/MockArbitrator.sol";

/// @title ArbitratedEscrowSymbolic
/// @notice Halmos symbolic proofs for the institutional variant, over the full input range.
/// @dev Same shape and discipline as the base escrow's tests/halmos. Halmos runs only `check_*`.
///      Agreements use a single symbolic-amount milestone so the `open` loop is bounded; the
///      money-flow, access-control, dispute, timeout, and liveness properties are then proven for
///      every amount, deadline, time, and caller the assumptions admit. The arbitrator is a
///      concrete MockArbitrator with zero fee, executed symbolically like the token.
///      Reproduce: see tests/halmos/README.md.
contract ArbitratedEscrowSymbolic is Test {
    ArbitratedEscrow escrow;
    MockERC20 token;
    MockArbitrator arb;

    address payer = address(0xA11CE);
    address payee = address(0xB0B);
    uint64 constant BASE_TIME = 1_000_000;

    function setUp() public {
        escrow = new ArbitratedEscrow();
        token = new MockERC20("T", "T");
        arb = new MockArbitrator(0);
        vm.warp(BASE_TIME);
    }

    function _open(uint128 amount, uint64 deadline) internal returns (uint256 id) {
        token.mint(payer, amount);
        vm.startPrank(payer);
        token.approve(address(escrow), amount);
        uint128[] memory m = new uint128[](1);
        m[0] = amount;
        ArbitratedEscrow.OpenParams memory p = ArbitratedEscrow.OpenParams({
            payee: payee,
            token: address(token),
            arbitrator: address(arb),
            compliance: address(0),
            milestones: m,
            deadline: deadline
        });
        id = escrow.open(p);
        vm.stopPrank();
    }

    function check_open_conserves(uint128 amount, uint64 deadline) public {
        vm.assume(amount > 0);
        vm.assume(deadline > BASE_TIME);
        uint256 before = token.balanceOf(address(escrow));
        uint256 id = _open(amount, deadline);
        ArbitratedEscrow.Agreement memory a = escrow.getAgreement(id);
        assertEq(uint256(a.total), uint256(amount), "total != amount");
        assertEq(uint256(a.released), 0, "released should be 0");
        assertTrue(a.status == ArbitratedEscrow.Status.Active, "not Active");
        assertEq(token.balanceOf(address(escrow)), before + amount, "balance gain != amount");
    }

    function check_release_pays_payee(uint128 amount, uint64 deadline) public {
        vm.assume(amount > 0);
        vm.assume(deadline > BASE_TIME);
        uint256 id = _open(amount, deadline);
        uint256 payeeBefore = token.balanceOf(payee);

        vm.prank(payer);
        escrow.releaseNext(id);

        assertEq(token.balanceOf(payee), payeeBefore + amount, "payee not paid exactly");
        assertTrue(escrow.getAgreement(id).status == ArbitratedEscrow.Status.Resolved, "not Resolved");
    }

    function check_release_only_payer(address caller, uint128 amount, uint64 deadline) public {
        vm.assume(amount > 0);
        vm.assume(deadline > BASE_TIME);
        vm.assume(caller != payer);
        uint256 id = _open(amount, deadline);
        vm.prank(caller);
        try escrow.releaseNext(id) {
            assertTrue(false, "non-payer released");
        } catch {
            assertTrue(escrow.getAgreement(id).status == ArbitratedEscrow.Status.Active);
        }
    }

    function check_claim_after_deadline_pays_payee(uint128 amount, uint64 deadline, uint64 t, address caller)
        public
    {
        vm.assume(amount > 0);
        vm.assume(deadline > BASE_TIME);
        uint256 id = _open(amount, deadline);
        vm.assume(t >= deadline);
        vm.warp(t);
        uint256 payeeBefore = token.balanceOf(payee);
        vm.prank(caller);
        escrow.claimRemainder(id);
        assertEq(token.balanceOf(payee), payeeBefore + amount, "payee not paid on claim");
        assertTrue(escrow.getAgreement(id).status == ArbitratedEscrow.Status.Resolved);
    }

    function check_claim_never_reverts_after_deadline(uint128 amount, uint64 deadline, uint64 t) public {
        vm.assume(amount > 0);
        vm.assume(deadline > BASE_TIME);
        uint256 id = _open(amount, deadline);
        vm.assume(t >= deadline);
        vm.warp(t);
        try escrow.claimRemainder(id) {
            assertTrue(escrow.getAgreement(id).status == ArbitratedEscrow.Status.Resolved);
        } catch {
            assertTrue(false, "claim reverted on an Active agreement past its deadline");
        }
    }

    function check_claim_before_deadline_reverts(uint128 amount, uint64 deadline, uint64 t) public {
        vm.assume(amount > 0);
        vm.assume(deadline > BASE_TIME);
        uint256 id = _open(amount, deadline);
        vm.assume(t >= BASE_TIME && t < deadline);
        vm.warp(t);
        vm.prank(payee);
        try escrow.claimRemainder(id) {
            assertTrue(false, "claim succeeded before deadline");
        } catch {
            assertTrue(escrow.getAgreement(id).status == ArbitratedEscrow.Status.Active);
        }
    }

    function check_rule_payee_pays_payee(uint128 amount, uint64 deadline) public {
        vm.assume(amount > 0);
        vm.assume(deadline > BASE_TIME);
        uint256 id = _open(amount, deadline);
        vm.prank(payer);
        escrow.dispute(id); // fee 0
        uint256 payeeBefore = token.balanceOf(payee);

        vm.prank(address(arb));
        escrow.rule(0, 1); // pay payee

        assertEq(token.balanceOf(payee), payeeBefore + amount, "payee not paid by ruling");
        assertTrue(escrow.getAgreement(id).status == ArbitratedEscrow.Status.Resolved);
    }

    function check_rule_payer_refunds_payer(uint128 amount, uint64 deadline) public {
        vm.assume(amount > 0);
        vm.assume(deadline > BASE_TIME);
        uint256 id = _open(amount, deadline);
        vm.prank(payer);
        escrow.dispute(id);
        uint256 payerBefore = token.balanceOf(payer);

        vm.prank(address(arb));
        escrow.rule(0, 2); // refund payer

        assertEq(token.balanceOf(payer), payerBefore + amount, "payer not refunded by ruling");
        assertTrue(escrow.getAgreement(id).status == ArbitratedEscrow.Status.Resolved);
    }

    function check_rule_only_arbitrator(address caller, uint128 amount, uint64 deadline) public {
        vm.assume(amount > 0);
        vm.assume(deadline > BASE_TIME);
        vm.assume(caller != address(arb));
        uint256 id = _open(amount, deadline);
        vm.prank(payer);
        escrow.dispute(id);
        vm.prank(caller);
        try escrow.rule(0, 1) {
            assertTrue(false, "non-arbitrator ruled");
        } catch {
            assertTrue(escrow.getAgreement(id).status == ArbitratedEscrow.Status.Disputed);
        }
    }

    function check_dispute_only_party(address caller, uint128 amount, uint64 deadline) public {
        vm.assume(amount > 0);
        vm.assume(deadline > BASE_TIME);
        vm.assume(caller != payer && caller != payee);
        uint256 id = _open(amount, deadline);
        vm.prank(caller);
        try escrow.dispute(id) {
            assertTrue(false, "non-party disputed");
        } catch {
            assertTrue(escrow.getAgreement(id).status == ArbitratedEscrow.Status.Active);
        }
    }

    function check_timeout_refunds_payer(uint128 amount, uint64 deadline, uint64 t) public {
        vm.assume(amount > 0);
        vm.assume(deadline > BASE_TIME);
        uint256 id = _open(amount, deadline);
        vm.prank(payer);
        escrow.dispute(id);
        uint64 dd = escrow.getAgreement(id).disputeDeadline;
        vm.assume(t >= dd);
        vm.warp(t);
        uint256 payerBefore = token.balanceOf(payer);
        escrow.timeoutDispute(id);
        assertEq(token.balanceOf(payer), payerBefore + amount, "payer not refunded on timeout");
        assertTrue(escrow.getAgreement(id).status == ArbitratedEscrow.Status.Resolved);
    }
}
