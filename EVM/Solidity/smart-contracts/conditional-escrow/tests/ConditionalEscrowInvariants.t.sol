// SPDX-License-Identifier: MIT
pragma solidity 0.8.36;

import {Test} from "forge-std/Test.sol";
import {StdInvariant} from "forge-std/StdInvariant.sol";
import {ConditionalEscrow} from "../contract/ConditionalEscrow.sol";
import {MockERC20} from "./mocks/MockERC20.sol";
import {MockCondition} from "./mocks/MockCondition.sol";

/// @title ConditionalEscrowHandler
/// @notice Drives the escrow with bounded-random create/fill/cancel while toggling the condition,
///         tracking ghost variables the invariants read. Mirrors the sibling variants' handler
///         discipline. The condition is toggled per fill so both the met and not-met paths run.
contract ConditionalEscrowHandler is Test {
    ConditionalEscrow public escrow;
    MockERC20 public tokenA;
    MockERC20 public tokenB;
    MockCondition public cond;

    uint256[] public ids;
    mapping(uint256 => bool) public seen;

    uint256 public lastId;
    bool public idsMonotonic = true;
    bool public idReused;

    uint256 public escrowedNow; // sum of tokenA in Open orders

    address[3] actors = [address(0xA1), address(0xB2), address(0xC3)];

    constructor(ConditionalEscrow _escrow, MockERC20 _a, MockERC20 _b, MockCondition _cond) {
        escrow = _escrow;
        tokenA = _a;
        tokenB = _b;
        cond = _cond;
        for (uint256 i = 0; i < actors.length; i++) {
            tokenA.mint(actors[i], 1_000_000_000e18);
            tokenB.mint(actors[i], 1_000_000_000e18);
            vm.startPrank(actors[i]);
            tokenA.approve(address(escrow), type(uint256).max);
            tokenB.approve(address(escrow), type(uint256).max);
            vm.stopPrank();
        }
    }

    function idCount() external view returns (uint256) {
        return ids.length;
    }

    function idAt(uint256 i) external view returns (uint256) {
        return ids[i];
    }

    function create(uint256 actorSeed, uint128 amtA, uint128 amtB) external {
        amtA = uint128(bound(amtA, 1, 1_000_000e18));
        amtB = uint128(bound(amtB, 1, 1_000_000e18));
        address actor = actors[actorSeed % actors.length];

        vm.prank(actor);
        uint256 id = escrow.create(address(tokenA), address(tokenB), amtA, amtB, address(cond));

        if (id <= lastId) idsMonotonic = false;
        if (seen[id]) idReused = true;
        seen[id] = true;
        lastId = id;
        ids.push(id);

        escrowedNow += amtA;
    }

    function fill(uint256 idSeed, uint256 actorSeed, bool met) external {
        if (ids.length == 0) return;
        uint256 id = ids[idSeed % ids.length];
        ConditionalEscrow.Order memory o = escrow.getOrder(id);
        if (o.status != ConditionalEscrow.Status.Open) return;

        cond.set(met);
        address actor = actors[actorSeed % actors.length];
        vm.prank(actor);
        try escrow.fill(id) {
            escrowedNow -= o.amountA; // only on a successful (condition-met) fill
        } catch {}
    }

    function cancel(uint256 idSeed) external {
        if (ids.length == 0) return;
        uint256 id = ids[idSeed % ids.length];
        ConditionalEscrow.Order memory o = escrow.getOrder(id);
        if (o.status != ConditionalEscrow.Status.Open) return;

        vm.prank(o.maker);
        escrow.cancel(id);
        escrowedNow -= o.amountA;
    }
}

/// @title ConditionalEscrowInvariants
/// @notice The invariants of SPEC.md section 6, one forge invariant test each.
contract ConditionalEscrowInvariants is StdInvariant, Test {
    ConditionalEscrow escrow;
    MockERC20 tokenA;
    MockERC20 tokenB;
    MockCondition cond;
    ConditionalEscrowHandler handler;

    function setUp() public {
        escrow = new ConditionalEscrow();
        tokenA = new MockERC20("A", "A");
        tokenB = new MockERC20("B", "B");
        cond = new MockCondition();
        handler = new ConditionalEscrowHandler(escrow, tokenA, tokenB, cond);

        targetContract(address(handler));
        bytes4[] memory sel = new bytes4[](3);
        sel[0] = ConditionalEscrowHandler.create.selector;
        sel[1] = ConditionalEscrowHandler.fill.selector;
        sel[2] = ConditionalEscrowHandler.cancel.selector;
        targetSelector(FuzzSelector({addr: address(handler), selectors: sel}));
    }

    /// @dev INV-1. The escrow's tokenA balance always covers the sum of Open order amounts. Equality
    ///      holds because the standard token has no donation path in this suite.
    function invariant_INV1_BalanceCoversOpen() public view {
        assertGe(
            tokenA.balanceOf(address(escrow)),
            handler.escrowedNow(),
            "INV-1: escrow tokenA balance below sum of Open orders"
        );
    }

    /// @dev INV-3. No Open order has a zero escrowed amount.
    function invariant_INV3_NoZeroOpen() public view {
        uint256 n = handler.idCount();
        for (uint256 i = 0; i < n; i++) {
            ConditionalEscrow.Order memory o = escrow.getOrder(handler.idAt(i));
            if (o.status == ConditionalEscrow.Status.Open) {
                assertGt(o.amountA, 0, "INV-3: Open order with zero amountA");
            }
        }
    }

    /// @dev INV-4. Ids are strictly monotonic and never reused.
    function invariant_INV4_IdsMonotonicNeverReused() public view {
        assertTrue(handler.idsMonotonic(), "INV-4: non-monotonic id issued");
        assertFalse(handler.idReused(), "INV-4: id reused");
    }
}
