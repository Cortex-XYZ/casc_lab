// SPDX-License-Identifier: MIT
pragma solidity 0.8.36;

import {Test} from "forge-std/Test.sol";
import {IEscrow} from "./IEscrow.sol";
import {CascEscrow} from "../contract/CascEscrow.sol";
import {NaiveEscrow} from "../contract/NaiveEscrow.sol";
import {MockERC20} from "./mocks/MockERC20.sol";
import {FeeOnTransferERC20} from "./mocks/FeeOnTransferERC20.sol";
import {InflatingERC20} from "./mocks/InflatingERC20.sol";

/// @title EscrowDifferential
/// @notice Runs both implementations on identical input and asserts identical
///         observable output: same success or failure, same issued id, same
///         `getOrder` tuple, same escrow balances.
/// @dev This closes a gap the shared suite alone leaves: the two implementations
///      run the shared suite separately, never against each other on one input. A12
///      was a divergence on the same input, CascEscrow truncating at storage and
///      NaiveEscrow in the getter, and it was found by reading the code while both
///      suites were green. This test is what would have caught it.
///
///      This file is NOT one of the frozen abstract files. It is a differential
///      harness, so it names both implementations directly, which the spec suite
///      must never do. It adds coverage; it changes nothing frozen.
///
///      Revert encodings differ by design: SPEC.md 8 rule 3 puts NaiveEscrow on
///      strings and 3.2 puts CascEscrow on custom errors. So the assertion is on the
///      reverting CONDITION, `ok` equal, never on the revert data. That is the same
///      line the frozen suite's hooks draw.
///
///      Token instances are shared between the two escrows in each run. The
///      observed-delta rule reads the escrow's own balance, keyed by address, so the
///      two record independent deltas from one token contract, and the token
///      addresses in the two `Order` tuples are then identical and comparable.
contract EscrowDifferential is Test {
    address internal maker = makeAddr("diffMaker");
    address internal taker = makeAddr("diffTaker");

    // Minimal surfaces for the shared token instances.
    // solhint-disable-next-line no-empty-blocks
    function _bal(address token, address who) internal view returns (uint256) {
        return IBal(token).balanceOf(who);
    }

    // --- Explicit boundary cases, deterministic ---

    /// @notice The A12 case, pinned from the failing side. tokenA credits more than
    ///         `uint128` can hold, and both implementations must reject it identically.
    function test_Diff_Uint128Overflow_BothRevertIdentically() public {
        (address casc, address naive, address tA, address tB) = _deploy(2, 0, type(uint128).max);
        _mintAndApprove(tA, tB, casc, naive, 1, 1);

        // observed delta = 1 + type(uint128).max = 2**128, over the bound.
        (bool okC,) = _create(casc, tA, tB, 1, 100);
        (bool okN,) = _create(naive, tA, tB, 1, 100);

        assertFalse(okC, "casc should reject overflow");
        assertFalse(okN, "naive should reject overflow");
    }

    /// @notice The same boundary from the passing side. Delta lands exactly on
    ///         `type(uint128).max`, and both must store that identical value.
    function test_Diff_Uint128Exact_BothStoreMax() public {
        (address casc, address naive, address tA, address tB) = _deploy(2, 0, uint256(type(uint128).max) - 1);
        _mintAndApprove(tA, tB, casc, naive, 1, 1);

        (bool okC, uint256 idC) = _create(casc, tA, tB, 1, 100);
        (bool okN, uint256 idN) = _create(naive, tA, tB, 1, 100);

        assertTrue(okC && okN, "both should accept a delta of exactly type(uint128).max");
        _assertOrdersEqual(casc, naive, idC, idN);
        assertEq(IEscrow(casc).getOrder(idC).amountA, type(uint128).max, "casc amountA");
        assertEq(IEscrow(naive).getOrder(idN).amountA, type(uint128).max, "naive amountA");
    }

    /// @notice A fee of 100 percent leaves an observed delta of zero, which both must
    ///         reject with their zero-amount error.
    function test_Diff_FullFeeZeroDelta_BothRevert() public {
        (address casc, address naive, address tA, address tB) = _deploy(1, 10_000, 0);
        _mintAndApprove(tA, tB, casc, naive, 100e18, 100e18);

        (bool okC,) = _create(casc, tA, tB, 100e18, 250e18);
        (bool okN,) = _create(naive, tA, tB, 100e18, 250e18);

        assertFalse(okC || okN, "a zero observed delta must be rejected by both");
    }

    // --- Fuzzed differential over the value classes ---

    /// @notice create then fill, both implementations, identical input.
    function testFuzz_Diff_CreateFill(
        uint8 kind,
        uint16 feeBps,
        uint128 bonus,
        uint128 amountA,
        uint128 amountB
    ) public {
        kind = uint8(bound(kind, 0, 2));
        feeBps = uint16(bound(feeBps, 0, 10_000));

        (address casc, address naive, address tA, address tB) = _deploy(kind, feeBps, bonus);
        _mintAndApprove(tA, tB, casc, naive, amountA, amountB);

        (bool okC, uint256 idC) = _create(casc, tA, tB, amountA, amountB);
        (bool okN, uint256 idN) = _create(naive, tA, tB, amountA, amountB);
        assertEq(okC, okN, "create outcome diverged");
        if (!okC) return;

        assertEq(idC, idN, "issued id diverged");
        _assertOrdersEqual(casc, naive, idC, idN);
        assertEq(_bal(tA, casc), _bal(tA, naive), "escrow tokenA balance diverged after create");

        (bool fC) = _fill(casc, idC);
        (bool fN) = _fill(naive, idN);
        assertEq(fC, fN, "fill outcome diverged");
        if (!fC) return;

        _assertOrdersEqual(casc, naive, idC, idN);
        assertEq(_bal(tA, casc), _bal(tA, naive), "escrow tokenA balance diverged after fill");
    }

    /// @notice create then cancel, both implementations, identical input.
    function testFuzz_Diff_CreateCancel(
        uint8 kind,
        uint16 feeBps,
        uint128 bonus,
        uint128 amountA,
        uint128 amountB
    ) public {
        kind = uint8(bound(kind, 0, 2));
        feeBps = uint16(bound(feeBps, 0, 10_000));

        (address casc, address naive, address tA, address tB) = _deploy(kind, feeBps, bonus);
        _mintAndApprove(tA, tB, casc, naive, amountA, amountB);

        (bool okC, uint256 idC) = _create(casc, tA, tB, amountA, amountB);
        (bool okN, uint256 idN) = _create(naive, tA, tB, amountA, amountB);
        assertEq(okC, okN, "create outcome diverged");
        if (!okC) return;

        _assertOrdersEqual(casc, naive, idC, idN);

        bool cC = _cancel(casc, idC);
        bool cN = _cancel(naive, idN);
        assertEq(cC, cN, "cancel outcome diverged");
        if (!cC) return;

        _assertOrdersEqual(casc, naive, idC, idN);
        assertEq(_bal(tA, casc), _bal(tA, naive), "escrow tokenA balance diverged after cancel");
    }

    // --- Machinery ---

    function _deploy(uint8 kind, uint256 feeBps, uint256 bonus)
        internal
        returns (address casc, address naive, address tA, address tB)
    {
        casc = address(new CascEscrow());
        naive = address(new NaiveEscrow());
        tA = _token(kind, feeBps, bonus, "TA");
        tB = _token(kind, feeBps, bonus, "TB");
    }

    function _token(uint8 kind, uint256 feeBps, uint256 bonus, string memory sym)
        internal
        returns (address t)
    {
        if (kind == 1) {
            t = address(new FeeOnTransferERC20(sym, sym, feeBps));
        } else if (kind == 2) {
            InflatingERC20 inf = new InflatingERC20(sym, sym);
            inf.setBonus(bonus);
            t = address(inf);
        } else {
            t = address(new MockERC20(sym, sym));
        }
    }

    /// @dev Mint the maker enough tokenA for a create against each escrow, the taker
    ///      enough tokenB for a fill against each, and approve both escrows. Amounts
    ///      are widened to uint256 so the doubling cannot overflow the mint.
    function _mintAndApprove(
        address tA,
        address tB,
        address casc,
        address naive,
        uint128 amountA,
        uint128 amountB
    ) internal {
        IMintable(tA).mint(maker, uint256(amountA) * 2 + 1);
        IMintable(tB).mint(taker, uint256(amountB) * 2 + 1);

        vm.startPrank(maker);
        IMintable(tA).approve(casc, type(uint256).max);
        IMintable(tA).approve(naive, type(uint256).max);
        vm.stopPrank();

        vm.startPrank(taker);
        IMintable(tB).approve(casc, type(uint256).max);
        IMintable(tB).approve(naive, type(uint256).max);
        vm.stopPrank();
    }

    function _create(address e, address tA, address tB, uint128 aA, uint128 aB)
        internal
        returns (bool ok, uint256 id)
    {
        vm.prank(maker);
        try IEscrow(e).create(tA, tB, aA, aB) returns (uint256 _id) {
            ok = true;
            id = _id;
        } catch {
            ok = false;
        }
    }

    function _fill(address e, uint256 id) internal returns (bool ok) {
        vm.prank(taker);
        try IEscrow(e).fill(id) {
            ok = true;
        } catch {
            ok = false;
        }
    }

    function _cancel(address e, uint256 id) internal returns (bool ok) {
        vm.prank(maker);
        try IEscrow(e).cancel(id) {
            ok = true;
        } catch {
            ok = false;
        }
    }

    function _assertOrdersEqual(address casc, address naive, uint256 idC, uint256 idN) internal view {
        IEscrow.Order memory a = IEscrow(casc).getOrder(idC);
        IEscrow.Order memory b = IEscrow(naive).getOrder(idN);
        assertEq(a.maker, b.maker, "maker diverged");
        assertEq(uint8(a.status), uint8(b.status), "status diverged");
        assertEq(a.tokenA, b.tokenA, "tokenA diverged");
        assertEq(a.tokenB, b.tokenB, "tokenB diverged");
        assertEq(a.amountA, b.amountA, "amountA diverged");
        assertEq(a.amountB, b.amountB, "amountB diverged");
    }
}

interface IBal {
    function balanceOf(address who) external view returns (uint256);
}

interface IMintable {
    function mint(address to, uint256 amount) external;
    function approve(address spender, uint256 amount) external returns (bool);
}
