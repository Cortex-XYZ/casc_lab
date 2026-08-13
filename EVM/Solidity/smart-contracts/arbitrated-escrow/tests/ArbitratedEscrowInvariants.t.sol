// SPDX-License-Identifier: MIT
pragma solidity 0.8.36;

import {Test} from "forge-std/Test.sol";
import {StdInvariant} from "forge-std/StdInvariant.sol";
import {ArbitratedEscrow} from "../contract/ArbitratedEscrow.sol";
import {MockERC20} from "./mocks/MockERC20.sol";
import {MockArbitrator} from "./mocks/MockArbitrator.sol";

/// @title ArbitratedEscrowHandler
/// @notice Drives the escrow across every action, tracking ids for the invariants to sweep.
contract ArbitratedEscrowHandler is Test {
    ArbitratedEscrow public escrow;
    MockERC20 public token;
    MockArbitrator public arb;

    uint256[] public ids;
    mapping(uint256 => bool) seen;
    uint256 public lastId;
    bool public idsMonotonic = true;
    bool public idReused;

    address[3] actors = [address(0xA1), address(0xB2), address(0xC3)];

    constructor(ArbitratedEscrow _escrow, MockERC20 _token, MockArbitrator _arb) {
        escrow = _escrow;
        token = _token;
        arb = _arb;
        for (uint256 i = 0; i < actors.length; i++) {
            token.mint(actors[i], 1_000_000_000e18);
            vm.prank(actors[i]);
            token.approve(address(escrow), type(uint256).max);
            vm.deal(actors[i], 100 ether);
        }
    }

    function idCount() external view returns (uint256) {
        return ids.length;
    }

    function idAt(uint256 i) external view returns (uint256) {
        return ids[i];
    }

    function open(uint256 actorSeed, uint128 m0, uint128 m1, uint64 dl) external {
        m0 = uint128(bound(m0, 1, 1_000_000e18));
        m1 = uint128(bound(m1, 1, 1_000_000e18));
        dl = uint64(bound(dl, block.timestamp + 1, block.timestamp + 3650 days));
        address actor = actors[actorSeed % actors.length];
        address payee = actors[(actorSeed + 1) % actors.length];

        uint128[] memory m = new uint128[](2);
        m[0] = m0;
        m[1] = m1;
        ArbitratedEscrow.OpenParams memory p = ArbitratedEscrow.OpenParams({
            payee: payee,
            token: address(token),
            arbitrator: address(arb),
            compliance: address(0),
            milestones: m,
            deadline: dl
        });
        vm.prank(actor);
        uint256 id = escrow.open(p);

        if (id <= lastId) idsMonotonic = false;
        if (seen[id]) idReused = true;
        seen[id] = true;
        lastId = id;
        ids.push(id);
    }

    function releaseNext(uint256 idSeed) external {
        if (ids.length == 0) return;
        uint256 id = ids[idSeed % ids.length];
        ArbitratedEscrow.Agreement memory a = escrow.getAgreement(id);
        if (a.status != ArbitratedEscrow.Status.Active) return;
        vm.prank(a.payer);
        escrow.releaseNext(id);
    }

    function claim(uint256 idSeed) external {
        if (ids.length == 0) return;
        uint256 id = ids[idSeed % ids.length];
        ArbitratedEscrow.Agreement memory a = escrow.getAgreement(id);
        if (a.status != ArbitratedEscrow.Status.Active || block.timestamp < a.deadline) return;
        escrow.claimRemainder(id);
    }

    function dispute(uint256 idSeed) external {
        if (ids.length == 0) return;
        uint256 id = ids[idSeed % ids.length];
        ArbitratedEscrow.Agreement memory a = escrow.getAgreement(id);
        if (a.status != ArbitratedEscrow.Status.Active) return;
        vm.prank(a.payer);
        escrow.dispute{value: 0.01 ether}(id);
    }

    function rule(uint256 idSeed, uint256 ruling) external {
        if (ids.length == 0) return;
        uint256 id = ids[idSeed % ids.length];
        ArbitratedEscrow.Agreement memory a = escrow.getAgreement(id);
        if (a.status != ArbitratedEscrow.Status.Disputed) return;
        arb.giveRuling(a.disputeID, bound(ruling, 0, 2));
    }

    function timeoutDispute(uint256 idSeed) external {
        if (ids.length == 0) return;
        uint256 id = ids[idSeed % ids.length];
        ArbitratedEscrow.Agreement memory a = escrow.getAgreement(id);
        if (a.status != ArbitratedEscrow.Status.Disputed || block.timestamp < a.disputeDeadline) {
            return;
        }
        escrow.timeoutDispute(id);
    }

    function warp(uint256 secs) external {
        vm.warp(block.timestamp + bound(secs, 1, 40 days));
    }
}

/// @title ArbitratedEscrowInvariants
/// @notice The invariants of SPEC.md section 6.
contract ArbitratedEscrowInvariants is StdInvariant, Test {
    ArbitratedEscrow escrow;
    MockERC20 token;
    MockArbitrator arb;
    ArbitratedEscrowHandler handler;

    function setUp() public {
        escrow = new ArbitratedEscrow();
        token = new MockERC20("Standard", "STD");
        arb = new MockArbitrator(0.01 ether);
        handler = new ArbitratedEscrowHandler(escrow, token, arb);

        targetContract(address(handler));
        bytes4[] memory sel = new bytes4[](7);
        sel[0] = ArbitratedEscrowHandler.open.selector;
        sel[1] = ArbitratedEscrowHandler.releaseNext.selector;
        sel[2] = ArbitratedEscrowHandler.claim.selector;
        sel[3] = ArbitratedEscrowHandler.dispute.selector;
        sel[4] = ArbitratedEscrowHandler.rule.selector;
        sel[5] = ArbitratedEscrowHandler.timeoutDispute.selector;
        sel[6] = ArbitratedEscrowHandler.warp.selector;
        targetSelector(FuzzSelector({addr: address(handler), selectors: sel}));
    }

    /// @dev INV-1. The escrow's token balance covers the unreleased remainder of every agreement
    ///      still holding funds (Active or Disputed).
    function invariant_INV1_BalanceCoversHeld() public view {
        uint256 held;
        uint256 n = handler.idCount();
        for (uint256 i = 0; i < n; i++) {
            ArbitratedEscrow.Agreement memory a = escrow.getAgreement(handler.idAt(i));
            if (a.status == ArbitratedEscrow.Status.Active || a.status == ArbitratedEscrow.Status.Disputed) {
                held += uint256(a.total) - uint256(a.released);
            }
        }
        assertGe(token.balanceOf(address(escrow)), held, "INV-1: balance below held remainder");
    }

    /// @dev INV-2. released never exceeds total, and a Resolved agreement has released == total.
    function invariant_INV2_ReleasedWithinTotal() public view {
        uint256 n = handler.idCount();
        for (uint256 i = 0; i < n; i++) {
            ArbitratedEscrow.Agreement memory a = escrow.getAgreement(handler.idAt(i));
            assertLe(uint256(a.released), uint256(a.total), "INV-2: released exceeds total");
            if (a.status == ArbitratedEscrow.Status.Resolved) {
                assertEq(uint256(a.released), uint256(a.total), "INV-2: Resolved not fully settled");
            }
        }
    }

    /// @dev INV-4. Ids are strictly monotonic and never reused.
    function invariant_INV4_IdsMonotonicNeverReused() public view {
        assertTrue(handler.idsMonotonic(), "INV-4: non-monotonic id");
        assertFalse(handler.idReused(), "INV-4: id reused");
    }
}
