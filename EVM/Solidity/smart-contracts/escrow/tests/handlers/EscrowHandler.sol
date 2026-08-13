// SPDX-License-Identifier: MIT
pragma solidity 0.8.36;

import {Test} from "forge-std/Test.sol";
import {Vm} from "forge-std/Vm.sol";
import {IEscrow} from "../IEscrow.sol";
import {MockERC20Base} from "../mocks/MockERC20Base.sol";

/// @title EscrowHandler
/// @notice The only contract the invariant fuzzer is allowed to call.
/// @dev Bounds the fuzzer into calls that can actually reach the escrow, and carries
///      the ghost state that INV-2, INV-4 and INV-5 need. Without a handler the
///      fuzzer spends its budget on random calldata that reverts at the ABI decoder
///      and the invariants pass vacuously.
///
///      `donate` is here deliberately. SPEC.md 6.1 says INV-1 is an inequality
///      precisely because anyone can transfer tokens to the escrow, so the fuzzer
///      must be able to do it. An INV-1 that never sees a donation is not testing
///      the sentence 6.1 wrote.
contract EscrowHandler is Test {
    IEscrow public immutable escrow;

    MockERC20Base[] internal tokens;
    mapping(address => uint256) internal tokenIndexPlusOne;

    address[] internal actors;

    uint256[] internal ids;
    mapping(uint256 => bool) internal idSeen;

    // INV-4 ghosts. `nextId` is private with no accessor in the SPEC.md section 3
    // interface, so monotonicity is observed through create's return value instead of
    // read from storage. See test/README.md, Gap 1.
    uint256 public lastIssuedId;
    bool public idsMonotonic = true;
    bool public idReused;

    // INV-2 ghosts.
    mapping(uint256 => IEscrow.Status) internal lastStatus;
    bool public absorbingViolated;

    // INV-5 ghosts.
    uint256 public stateChanges;
    uint256 public escrowEventsEmitted;
    bool public eventRuleViolated;

    uint128 internal constant MAX_AMOUNT = 1e24;

    constructor(IEscrow escrow_, MockERC20Base[] memory tokens_, address[] memory actors_) {
        escrow = escrow_;
        for (uint256 i = 0; i < tokens_.length; i++) {
            tokens.push(tokens_[i]);
            tokenIndexPlusOne[address(tokens_[i])] = i + 1;
        }
        actors = actors_;
    }

    // ---------------------------------------------------------------------
    // views for the invariant assertions
    // ---------------------------------------------------------------------

    function tokenCount() external view returns (uint256) {
        return tokens.length;
    }

    function tokenAt(uint256 i) external view returns (MockERC20Base) {
        return tokens[i];
    }

    /// @return 0 when the address is not one of ours, otherwise index + 1.
    function tokenIndexOf(address t) external view returns (uint256) {
        return tokenIndexPlusOne[t];
    }

    function idCount() external view returns (uint256) {
        return ids.length;
    }

    function idAt(uint256 i) external view returns (uint256) {
        return ids[i];
    }

    // ---------------------------------------------------------------------
    // actions
    // ---------------------------------------------------------------------

    function create(uint256 actorSeed, uint256 aSeed, uint256 bSeed, uint128 amtA, uint128 amtB) public {
        address actor = _actor(actorSeed);
        MockERC20Base tA = tokens[bound(aSeed, 0, tokens.length - 1)];
        MockERC20Base tB = tokens[bound(bSeed, 0, tokens.length - 1)];

        // Zero is left reachable on purpose: SPEC.md 5.4 rejects it and INV-3 asserts
        // that no Open order was ever created with it.
        amtA = uint128(bound(amtA, 0, MAX_AMOUNT));
        amtB = uint128(bound(amtB, 0, MAX_AMOUNT));

        tA.mint(actor, amtA);
        vm.prank(actor);
        tA.approve(address(escrow), amtA);

        vm.recordLogs();
        vm.prank(actor);
        try escrow.create(address(tA), address(tB), amtA, amtB) returns (uint256 id) {
            _accountEvents(true);
            _recordIssuedId(id);
            _syncStatus(id);
        } catch {
            _accountEvents(false);
        }
    }

    function fill(uint256 actorSeed, uint256 idSeed) public {
        if (ids.length == 0) return;
        address actor = _actor(actorSeed);
        uint256 id = ids[bound(idSeed, 0, ids.length - 1)];

        IEscrow.Order memory o = escrow.getOrder(id);
        if (o.tokenB != address(0)) {
            MockERC20Base tB = MockERC20Base(o.tokenB);
            tB.mint(actor, o.amountB);
            vm.prank(actor);
            tB.approve(address(escrow), o.amountB);
        }

        vm.recordLogs();
        vm.prank(actor);
        try escrow.fill(id) {
            _accountEvents(true);
        } catch {
            _accountEvents(false);
        }
        _syncStatus(id);
    }

    function cancel(uint256 actorSeed, uint256 idSeed) public {
        if (ids.length == 0) return;
        address actor = _actor(actorSeed);
        uint256 id = ids[bound(idSeed, 0, ids.length - 1)];

        vm.recordLogs();
        vm.prank(actor);
        try escrow.cancel(id) {
            _accountEvents(true);
        } catch {
            _accountEvents(false);
        }
        _syncStatus(id);
    }

    /// @dev The donation path INV-1's inequality exists for. SPEC.md 6.1.
    function donate(uint256 actorSeed, uint256 tokenSeed, uint128 amount) public {
        address actor = _actor(actorSeed);
        MockERC20Base t = tokens[bound(tokenSeed, 0, tokens.length - 1)];
        amount = uint128(bound(amount, 0, MAX_AMOUNT));

        t.mint(actor, amount);
        vm.prank(actor);
        // Low level: the mock family does not share a transfer signature, because the
        // return shape is the thing under test.
        (bool ok,) = address(t).call(abi.encodeWithSignature("transfer(address,uint256)", address(escrow), amount));
        ok; // a donation that fails is not interesting and must not abort the run
    }

    /// @dev INV-2 over orders no action touched. `_syncStatus` alone only watches the
    ///      id an action aimed at, so it cannot see order X's status move while order Y
    ///      is being filled. A storage collision does exactly that without ever reusing
    ///      an id, so INV-4's `idReused` would not catch it either. Called from the
    ///      invariant, never fuzzed.
    function sweepAbsorbing() external {
        for (uint256 i = 0; i < ids.length; i++) {
            _syncStatus(ids[i]);
        }
    }

    // ---------------------------------------------------------------------
    // ghost bookkeeping
    // ---------------------------------------------------------------------

    function _actor(uint256 seed) internal view returns (address) {
        return actors[bound(seed, 0, actors.length - 1)];
    }

    function _recordIssuedId(uint256 id) internal {
        if (idSeen[id]) {
            idReused = true;
        } else {
            idSeen[id] = true;
            ids.push(id);
        }
        if (id <= lastIssuedId) idsMonotonic = false;
        lastIssuedId = id;
    }

    /// @dev INV-2. Filled and Cancelled are absorbing.
    function _syncStatus(uint256 id) internal {
        IEscrow.Status current = escrow.getOrder(id).status;
        IEscrow.Status previous = lastStatus[id];
        if (previous == IEscrow.Status.Filled || previous == IEscrow.Status.Cancelled) {
            if (current != previous) absorbingViolated = true;
        }
        lastStatus[id] = current;
    }

    /// @dev INV-5. Exactly one event per state change, and no event without one.
    ///      Counts only logs whose emitter is the escrow, so mock token Transfer logs
    ///      do not inflate the count.
    function _accountEvents(bool stateChanged) internal {
        Vm.Log[] memory logs = vm.getRecordedLogs();
        uint256 emitted;
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].emitter == address(escrow)) emitted++;
        }

        if (stateChanged) {
            stateChanges += 1;
            escrowEventsEmitted += emitted;
            if (emitted != 1) eventRuleViolated = true;
        } else if (emitted != 0) {
            // A reverted call emits nothing, so this means an event fired on a path
            // that changed no state.
            eventRuleViolated = true;
        }
    }
}
