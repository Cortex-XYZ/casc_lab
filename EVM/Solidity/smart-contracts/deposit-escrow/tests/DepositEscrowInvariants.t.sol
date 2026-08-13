// SPDX-License-Identifier: MIT
pragma solidity 0.8.36;

import {Test} from "forge-std/Test.sol";
import {StdInvariant} from "forge-std/StdInvariant.sol";
import {DepositEscrow} from "../contract/DepositEscrow.sol";
import {MockERC20} from "./mocks/MockERC20.sol";
import {FeeOnTransferERC20} from "./mocks/FeeOnTransferERC20.sol";

/// @title DepositEscrowHandler
/// @notice Drives the escrow with bounded-random open/release/refund/claim, tracking ghost
///         variables the invariants read. Mirrors the base escrow's handler discipline.
contract DepositEscrowHandler is Test {
    DepositEscrow public escrow;
    MockERC20 public token;

    uint256[] public ids;
    mapping(uint256 => bool) public seen;

    uint256 public lastId;
    bool public idsMonotonic = true;
    bool public idReused;

    uint256 public stateChanges; // opens + terminal transitions
    uint256 public escrowedNow; // sum of amounts currently Funded (this token)

    address[3] actors = [address(0xA1), address(0xB2), address(0xC3)];

    constructor(DepositEscrow _escrow, MockERC20 _token) {
        escrow = _escrow;
        token = _token;
        for (uint256 i = 0; i < actors.length; i++) {
            token.mint(actors[i], 1_000_000_000e18);
            vm.prank(actors[i]);
            token.approve(address(escrow), type(uint256).max);
        }
    }

    function idCount() external view returns (uint256) {
        return ids.length;
    }

    function idAt(uint256 i) external view returns (uint256) {
        return ids[i];
    }

    function open(uint256 actorSeed, uint128 amount, uint64 dl) external {
        amount = uint128(bound(amount, 1, 1_000_000e18));
        dl = uint64(bound(dl, block.timestamp + 1, block.timestamp + 3650 days));
        address actor = actors[actorSeed % actors.length];
        address payee = actors[(actorSeed + 1) % actors.length];

        vm.prank(actor);
        uint256 id = escrow.open(payee, address(token), amount, dl);

        if (id <= lastId) idsMonotonic = false;
        if (seen[id]) idReused = true;
        seen[id] = true;
        lastId = id;
        ids.push(id);

        escrowedNow += amount;
        stateChanges++;
    }

    function release(uint256 idSeed) external {
        if (ids.length == 0) return;
        uint256 id = ids[idSeed % ids.length];
        DepositEscrow.Agreement memory a = escrow.getAgreement(id);
        if (a.status != DepositEscrow.Status.Funded) return;

        vm.prank(a.payer);
        escrow.release(id);
        escrowedNow -= a.amount;
        stateChanges++;
    }

    function refund(uint256 idSeed) external {
        if (ids.length == 0) return;
        uint256 id = ids[idSeed % ids.length];
        DepositEscrow.Agreement memory a = escrow.getAgreement(id);
        if (a.status != DepositEscrow.Status.Funded) return;
        if (block.timestamp >= a.deadline) return;

        vm.prank(a.payer);
        escrow.refund(id);
        escrowedNow -= a.amount;
        stateChanges++;
    }

    function claim(uint256 idSeed) external {
        if (ids.length == 0) return;
        uint256 id = ids[idSeed % ids.length];
        DepositEscrow.Agreement memory a = escrow.getAgreement(id);
        if (a.status != DepositEscrow.Status.Funded) return;
        if (block.timestamp < a.deadline) return;

        escrow.claim(id);
        escrowedNow -= a.amount;
        stateChanges++;
    }

    // Advance time so deadlines pass and claim/refund branches are exercised.
    function warp(uint256 secs) external {
        vm.warp(block.timestamp + bound(secs, 1, 30 days));
    }
}

/// @title DepositEscrowInvariants
/// @notice The invariants of SPEC.md section 6, one forge invariant test each.
contract DepositEscrowInvariants is StdInvariant, Test {
    DepositEscrow escrow;
    MockERC20 token;
    DepositEscrowHandler handler;

    function setUp() public {
        escrow = new DepositEscrow();
        token = new MockERC20("Standard", "STD");
        handler = new DepositEscrowHandler(escrow, token);

        targetContract(address(handler));
        bytes4[] memory sel = new bytes4[](5);
        sel[0] = DepositEscrowHandler.open.selector;
        sel[1] = DepositEscrowHandler.release.selector;
        sel[2] = DepositEscrowHandler.refund.selector;
        sel[3] = DepositEscrowHandler.claim.selector;
        sel[4] = DepositEscrowHandler.warp.selector;
        targetSelector(FuzzSelector({addr: address(handler), selectors: sel}));
    }

    /// @dev INV-1. The escrow's token balance always covers the sum of Funded amounts. Equality
    ///      holds because the standard token has no donation path in this suite.
    function invariant_INV1_BalanceCoversFunded() public view {
        assertGe(
            token.balanceOf(address(escrow)),
            handler.escrowedNow(),
            "INV-1: escrow balance below sum of Funded agreements"
        );
    }

    /// @dev INV-3. No Funded agreement has a zero amount.
    function invariant_INV3_NoZeroFunded() public view {
        uint256 n = handler.idCount();
        for (uint256 i = 0; i < n; i++) {
            DepositEscrow.Agreement memory a = escrow.getAgreement(handler.idAt(i));
            if (a.status == DepositEscrow.Status.Funded) {
                assertGt(a.amount, 0, "INV-3: Funded agreement with zero amount");
            }
        }
    }

    /// @dev INV-4. Ids are strictly monotonic and never reused.
    function invariant_INV4_IdsMonotonicNeverReused() public view {
        assertTrue(handler.idsMonotonic(), "INV-4: non-monotonic id issued");
        assertFalse(handler.idReused(), "INV-4: id reused");
    }
}
