// SPDX-License-Identifier: MIT
pragma solidity 0.8.36;

import {Test} from "forge-std/Test.sol";
import {DepositEscrow} from "../../contract/DepositEscrow.sol";
import {MockERC20} from "../mocks/MockERC20.sol";

/// @title DepositEscrowSymbolic
/// @notice Halmos symbolic proofs for the deposit-release variant, over the full input range.
/// @dev Same shape as the base escrow's tests/halmos. Halmos runs only `check_*`, so the forge
///      suites are untouched. Standard MockERC20, symbolic amounts, deadlines, callers, and time
///      (via vm.warp of a symbolic value). A pass is a proof under the stated assumptions.
///      Reproduce: see tests/halmos/README.md.
contract DepositEscrowSymbolic is Test {
    DepositEscrow escrow;
    MockERC20 token;

    address payer = address(0xA11CE);
    address payee = address(0xB0B);

    uint64 constant BASE_TIME = 1_000_000;

    function setUp() public {
        escrow = new DepositEscrow();
        token = new MockERC20("T", "T");
        vm.warp(BASE_TIME);
    }

    function _open(uint128 amount, uint64 deadline) internal returns (uint256 id) {
        token.mint(payer, amount);
        vm.startPrank(payer);
        token.approve(address(escrow), amount);
        id = escrow.open(payee, address(token), amount, deadline);
        vm.stopPrank();
    }

    /// @dev A successful open pulls exactly `amount` and records it, with status Funded and the
    ///      payer recorded.
    function check_open_conserves_and_records(uint128 amount, uint64 deadline) public {
        vm.assume(amount > 0);
        vm.assume(deadline > BASE_TIME);

        uint256 escrowBefore = token.balanceOf(address(escrow));
        uint256 id = _open(amount, deadline);

        DepositEscrow.Agreement memory a = escrow.getAgreement(id);
        assertEq(uint256(a.amount), uint256(amount), "stored amount wrong");
        assertEq(a.payer, payer, "payer not recorded");
        assertEq(a.payee, payee, "payee not recorded");
        assertTrue(a.status == DepositEscrow.Status.Funded, "not Funded");
        assertEq(token.balanceOf(address(escrow)), escrowBefore + amount, "balance gain != amount");
    }

    /// @dev release by the payer pays the payee exactly and empties the escrow of the amount.
    function check_release_pays_payee(uint128 amount, uint64 deadline) public {
        vm.assume(amount > 0);
        vm.assume(deadline > BASE_TIME);
        uint256 id = _open(amount, deadline);

        uint256 payeeBefore = token.balanceOf(payee);
        uint256 escrowBefore = token.balanceOf(address(escrow));

        vm.prank(payer);
        escrow.release(id);

        assertEq(token.balanceOf(payee), payeeBefore + amount, "payee not paid exactly");
        assertEq(token.balanceOf(address(escrow)), escrowBefore - amount, "escrow not drained");
        assertTrue(escrow.getAgreement(id).status == DepositEscrow.Status.Released, "not Released");
    }

    /// @dev refund before the deadline returns the amount to the payer exactly.
    function check_refund_pays_payer(uint128 amount, uint64 deadline) public {
        vm.assume(amount > 0);
        vm.assume(deadline > BASE_TIME); // still before deadline at BASE_TIME
        uint256 id = _open(amount, deadline);

        uint256 payerBefore = token.balanceOf(payer);
        vm.prank(payer);
        escrow.refund(id);

        assertEq(token.balanceOf(payer), payerBefore + amount, "payer not refunded exactly");
        assertTrue(escrow.getAgreement(id).status == DepositEscrow.Status.Refunded, "not Refunded");
    }

    /// @dev claim at or after the deadline pays the payee, whoever calls it. Time is symbolic.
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
        escrow.claim(id);

        assertEq(token.balanceOf(payee), payeeBefore + amount, "payee not paid on claim");
        assertTrue(escrow.getAgreement(id).status == DepositEscrow.Status.Released, "not Released");
    }

    /// @dev Liveness: a Funded agreement at or after its deadline is always claimable. If claim
    ///      reverts under those conditions, funds could strand; this proves it cannot.
    function check_claim_never_reverts_after_deadline(uint128 amount, uint64 deadline, uint64 t)
        public
    {
        vm.assume(amount > 0);
        vm.assume(deadline > BASE_TIME);
        uint256 id = _open(amount, deadline);

        vm.assume(t >= deadline);
        vm.warp(t);

        try escrow.claim(id) {
            assertTrue(escrow.getAgreement(id).status == DepositEscrow.Status.Released);
        } catch {
            assertTrue(false, "claim reverted on a Funded agreement past its deadline");
        }
    }

    /// @dev Only the payer can release. Any other caller reverts and the agreement stays Funded.
    function check_release_only_payer(address caller, uint128 amount, uint64 deadline) public {
        vm.assume(amount > 0);
        vm.assume(deadline > BASE_TIME);
        vm.assume(caller != payer);
        uint256 id = _open(amount, deadline);

        vm.prank(caller);
        try escrow.release(id) {
            assertTrue(false, "non-payer released");
        } catch {
            assertTrue(escrow.getAgreement(id).status == DepositEscrow.Status.Funded);
        }
    }

    /// @dev Only the payer can refund, and only before the deadline. A non-payer, or anyone at or
    ///      after the deadline, reverts.
    function check_refund_only_payer_before_deadline(
        address caller,
        uint128 amount,
        uint64 deadline,
        uint64 t
    ) public {
        vm.assume(amount > 0);
        vm.assume(deadline > BASE_TIME);
        uint256 id = _open(amount, deadline);

        vm.assume(t >= BASE_TIME);
        vm.warp(t);
        vm.assume(caller != payer || t >= deadline); // not (payer AND before deadline)

        vm.prank(caller);
        try escrow.refund(id) {
            assertTrue(false, "refund succeeded outside payer-before-deadline");
        } catch {
            assertTrue(escrow.getAgreement(id).status == DepositEscrow.Status.Funded);
        }
    }

    /// @dev claim before the deadline always reverts, so the payee cannot pull early.
    function check_claim_before_deadline_reverts(uint128 amount, uint64 deadline, uint64 t) public {
        vm.assume(amount > 0);
        vm.assume(deadline > BASE_TIME);
        uint256 id = _open(amount, deadline);

        vm.assume(t >= BASE_TIME && t < deadline);
        vm.warp(t);

        vm.prank(payee);
        try escrow.claim(id) {
            assertTrue(false, "claim succeeded before deadline");
        } catch {
            assertTrue(escrow.getAgreement(id).status == DepositEscrow.Status.Funded);
        }
    }

    /// @dev open rejects a zero amount, so no Funded agreement carries a zero amount.
    function check_open_rejects_zero_amount(uint64 deadline) public {
        vm.assume(deadline > BASE_TIME);
        token.mint(payer, 1);
        vm.startPrank(payer);
        token.approve(address(escrow), 1);
        try escrow.open(payee, address(token), 0, deadline) returns (uint256) {
            assertTrue(false, "open accepted zero amount");
        } catch {}
        vm.stopPrank();
    }
}
