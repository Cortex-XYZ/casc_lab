// SPDX-License-Identifier: MIT
pragma solidity 0.8.36;

import {Test} from "forge-std/Test.sol";
import {StdInvariant} from "forge-std/StdInvariant.sol";
import {IEscrow} from "./IEscrow.sol";
import {EscrowHandler} from "./handlers/EscrowHandler.sol";
import {MockERC20Base} from "./mocks/MockERC20Base.sol";
import {MockERC20} from "./mocks/MockERC20.sol";
import {ReturnsNothingERC20} from "./mocks/ReturnsNothingERC20.sol";
import {FeeOnTransferERC20} from "./mocks/FeeOnTransferERC20.sol";

/// @title EscrowInvariants
/// @notice The five invariants of SPEC.md section 6, one forge invariant test each.
/// @dev Abstract, and address-driven, for the same reason as EscrowSpec.
///
///      The token set is standard, returns-nothing and fee-on-transfer. All three are
///      in the SPEC.md 5.1 supported class, so the invariants must hold across all of
///      them. Fee-on-transfer is the one that matters: it is the class SPEC.md 5.2
///      says is a real fund-loss bug without the observed-delta rule, and INV-1 is
///      what fails if that rule is ever dropped.
///
///      The malicious re-entering token is deliberately NOT in this set. It re-enters
///      and settles a second order inside one handler action, which is two state
///      changes in one call, and INV-5's one-event-per-state-change accounting counts
///      per call. Reentrancy is covered by named tests E7, E8 and E9 instead. Stated
///      here so the omission is a decision on the record and not a gap.
abstract contract EscrowInvariants is StdInvariant, Test {
    IEscrow internal escrow;
    EscrowHandler internal handler;

    function deployEscrow() internal virtual returns (address);

    function setUp() public virtual {
        address deployed = deployEscrow();
        require(
            deployed.code.length > 0,
            "EscrowInvariants: no implementation at the address under test. See test/README.md."
        );
        escrow = IEscrow(deployed);

        MockERC20Base[] memory tokens = new MockERC20Base[](3);
        tokens[0] = new MockERC20("Standard", "STD");
        tokens[1] = new ReturnsNothingERC20("Quiet", "QUIET");
        tokens[2] = new FeeOnTransferERC20("Fee", "FEE", 100);

        address[] memory actors = new address[](3);
        actors[0] = makeAddr("alice");
        actors[1] = makeAddr("bob");
        actors[2] = makeAddr("carol");

        handler = new EscrowHandler(escrow, tokens, actors);

        targetContract(address(handler));

        bytes4[] memory selectors = new bytes4[](4);
        selectors[0] = EscrowHandler.create.selector;
        selectors[1] = EscrowHandler.fill.selector;
        selectors[2] = EscrowHandler.cancel.selector;
        selectors[3] = EscrowHandler.donate.selector;
        targetSelector(FuzzSelector({addr: address(handler), selectors: selectors}));
    }

    // =====================================================================
    // SPEC.md section 6.
    // =====================================================================

    /// @dev INV-1. For every token T, balanceOf(escrow) >= sum of amountA over Open
    ///      orders where tokenA == T. O1.4.
    ///
    ///      An inequality, not an equality, and SPEC.md 6.1 is the reason: anyone can
    ///      transfer tokens to the escrow, so equality fails on a donation rather than
    ///      on a bug. The handler donates, so this invariant sees that slack. The slack
    ///      is never negative, and that is the property.
    ///
    ///      Depth is capped below foundry.toml's 500 because this sweeps every id on
    ///      every step, which is quadratic in depth.
    /// forge-config: default.invariant.runs = 128
    /// forge-config: default.invariant.depth = 100
    function invariant_INV1_EscrowBalanceCoversOpenOrders() public view {
        uint256 tokenN = handler.tokenCount();
        uint256[] memory sums = new uint256[](tokenN);

        uint256 idN = handler.idCount();
        for (uint256 i = 0; i < idN; i++) {
            IEscrow.Order memory o = escrow.getOrder(handler.idAt(i));
            if (o.status != IEscrow.Status.Open) continue;
            uint256 idx = handler.tokenIndexOf(o.tokenA);
            if (idx == 0) continue;
            sums[idx - 1] += o.amountA;
        }

        for (uint256 t = 0; t < tokenN; t++) {
            MockERC20Base token = handler.tokenAt(t);
            assertGe(
                token.balanceOf(address(escrow)),
                sums[t],
                "INV-1: escrow balance is below the sum of its Open orders in this token"
            );
        }
    }

    /// @dev INV-2. Filled and Cancelled are absorbing. Once set, status never changes
    ///      again. O1.5.
    /// forge-config: default.invariant.runs = 128
    /// forge-config: default.invariant.depth = 100
    function invariant_INV2_FilledAndCancelledAreAbsorbing() public {
        handler.sweepAbsorbing();
        assertFalse(
            handler.absorbingViolated(),
            "INV-2: an order left Filled or Cancelled after reaching it"
        );
    }

    /// @dev INV-3. No Open order has amountA == 0 or amountB == 0. O1.11.
    /// forge-config: default.invariant.runs = 128
    /// forge-config: default.invariant.depth = 100
    function invariant_INV3_NoOpenOrderHasZeroAmount() public view {
        uint256 idN = handler.idCount();
        for (uint256 i = 0; i < idN; i++) {
            uint256 id = handler.idAt(i);
            IEscrow.Order memory o = escrow.getOrder(id);
            if (o.status != IEscrow.Status.Open) continue;
            assertGt(o.amountA, 0, "INV-3: an Open order has amountA == 0");
            assertGt(o.amountB, 0, "INV-3: an Open order has amountB == 0");
        }
    }

    /// @dev INV-4. Ids are strictly monotonic and never reused. O1.5.
    ///
    ///      SPEC.md 4.2 states this over `nextId`, which is private and has no accessor
    ///      in the section 3 interface. This asserts the observable consequence instead,
    ///      taken from create's return value: every issued id is strictly greater than
    ///      the last, and no id is ever issued twice. Reading `nextId` directly would
    ///      mean `vm.load` at a fixed slot, and SPEC.md section 8 rule 2 forces
    ///      NaiveEscrow to a different layout, so a slot read would not be
    ///      implementation-agnostic. See test/README.md, Gap 1.
    function invariant_INV4_IdsAreMonotonicAndNeverReused() public view {
        assertTrue(handler.idsMonotonic(), "INV-4: create issued an id that did not exceed the previous one");
        assertFalse(handler.idReused(), "INV-4: an id was issued twice");
    }

    /// @dev INV-5. Every state change emitted exactly one event. O1.10.
    ///
    ///      Two assertions, because the equality alone is satisfiable by a contract that
    ///      emits zero events on one transition and two on another. The flag catches the
    ///      per-call violation; the equality catches the aggregate.
    function invariant_INV5_OneEventPerStateChange() public view {
        assertFalse(
            handler.eventRuleViolated(),
            "INV-5: a call changed state without emitting exactly one event"
        );
        assertEq(
            handler.escrowEventsEmitted(),
            handler.stateChanges(),
            "INV-5: total escrow events does not equal total state changes"
        );
    }
}
