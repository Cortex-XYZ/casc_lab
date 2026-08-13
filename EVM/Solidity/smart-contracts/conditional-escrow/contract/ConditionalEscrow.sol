// SPDX-License-Identifier: MIT
pragma solidity 0.8.36;

/// @dev Minimal EIP-20 surface, as in the base escrow.
interface IERC20 {
    function transfer(address to, uint256 value) external returns (bool);
    function transferFrom(address from, address to, uint256 value) external returns (bool);
    function balanceOf(address who) external view returns (uint256);
}

/// @dev The oracle extension seam. A condition is any contract that answers one question: may this
///      order settle now. The escrow calls `isMet()` and settles only if it returns true, so the
///      escrow never learns which oracle, feed, or rule is behind the answer. A condition is `view`,
///      so the escrow's call is a staticcall: it cannot mutate state or re-enter with an effect.
///      Everything oracle-specific lives in the condition contract. See oracles/customization for
///      the provider adapters and the recipes.
interface ICondition {
    function isMet() external view returns (bool);
}

/// @title ConditionalEscrow
/// @author CASC Escrow, iteration 2 (conditional variant)
/// @notice A two-party ERC20 swap whose fill is gated on an external condition. A maker escrows
///         tokenA, names the tokenB amount required, and attaches a condition contract. A taker may
///         fill only while the condition holds; the maker may cancel before a fill and recover
///         tokenA. The condition is the oracle attachment point: a price threshold, a proof of
///         reserve, a resolved event, or any predicate a developer writes behind `ICondition`.
/// @dev This is the conditional member of the escrow family, beside the two-party swap
///      (`../escrow/`), the deposit-release escrow (`../deposit-escrow/`), and the arbitrated escrow
///      (`../arbitrated-escrow/`). It reuses the base escrow's safety rules verbatim: the
///      observed-delta deposit rule (SPEC.md 5.2), Checks-Effects-Interactions ordering (7), and the
///      OpenZeppelin v5.0.0 SafeERC20-matching bubbling wrapper (5.1). The only new element is the
///      condition check in `fill`, and the `ICondition` seam that keeps the oracle out of this
///      contract entirely.
contract ConditionalEscrow {
    /// @notice Order lifecycle. Filled and Cancelled are absorbing. SPEC.md 2.
    enum Status {
        None,
        Open,
        Filled,
        Cancelled
    }

    /// @notice An order. Field order is the ABI tuple returned by `getOrder`. SPEC.md 4.1.
    /// @dev Packing is not optimized here; like the arbitrated variant this carries no
    ///      gas-comparison deliverable, so clarity is chosen over slot packing. `amountA` is the
    ///      observed amount, not the requested amount (5.2). `condition` is the oracle seam.
    struct Order {
        address maker;
        Status status;
        address tokenA;
        address tokenB;
        uint128 amountA;
        uint128 amountB;
        address condition;
    }

    /// @notice SPEC.md 3.1. One event per transition.
    event OrderCreated(
        uint256 indexed id,
        address indexed maker,
        address indexed tokenA,
        address tokenB,
        uint128 amountA,
        uint128 amountB,
        address condition
    );
    event OrderFilled(uint256 indexed id, address indexed taker);
    event OrderCancelled(uint256 indexed id);

    /// @notice SPEC.md 3.2.
    error OrderNotOpen(uint256 id);
    error NotMaker(uint256 id, address caller);
    error ConditionNotMet(uint256 id);
    error ZeroAmount();
    error ZeroAddress();
    error TransferFailed(address token);
    error AmountOverflow();

    /// @dev SPEC.md 4.2. A mapping, never an array, so cost does not depend on how many orders
    ///      exist. Monotonic ids; the first issued id is 1, id 0 is the None sentinel.
    mapping(uint256 => Order) private orders;
    uint256 private nextId;

    /// @notice Escrow tokenA and open a conditional order for tokenB.
    /// @dev Records the observed balance delta rather than the requested amount (SPEC.md 5.2). The
    ///      condition must be a non-zero address: an unconditional swap is the base escrow's job, so
    ///      this variant always carries a condition.
    /// @param tokenA Token escrowed by the maker.
    /// @param tokenB Token the taker must supply.
    /// @param amountA Amount of tokenA to pull from the maker.
    /// @param amountB Amount of tokenB the taker must pay.
    /// @param condition Predicate that must return true for a fill to settle.
    /// @return id The new order id.
    function create(
        address tokenA,
        address tokenB,
        uint128 amountA,
        uint128 amountB,
        address condition
    ) external returns (uint256 id) {
        if (amountA == 0 || amountB == 0) revert ZeroAmount();
        if (tokenA == address(0) || tokenB == address(0) || condition == address(0)) {
            revert ZeroAddress();
        }

        uint256 balanceBefore = IERC20(tokenA).balanceOf(address(this));
        _safeTransferFrom(tokenA, msg.sender, address(this), amountA);
        uint256 delta = IERC20(tokenA).balanceOf(address(this)) - balanceBefore;
        if (delta == 0) revert ZeroAmount();
        // SPEC.md 5.2. Checked explicitly so the cast below is provably exact, mirroring the base
        // escrow's A12 amendment.
        if (delta > type(uint128).max) revert AmountOverflow();

        // forge-lint: disable-next-line(unsafe-typecast)
        uint128 observed = uint128(delta);

        // Cannot realistically overflow: one increment per create.
        unchecked {
            id = ++nextId;
        }

        orders[id] = Order({
            maker: msg.sender,
            status: Status.Open,
            tokenA: tokenA,
            tokenB: tokenB,
            amountA: observed,
            amountB: amountB,
            condition: condition
        });

        emit OrderCreated(id, msg.sender, tokenA, tokenB, observed, amountB, condition);
    }

    /// @notice Fill an open order when its condition holds: pay tokenB to the maker, receive the
    ///         escrowed tokenA.
    /// @dev Checks-Effects-Interactions, SPEC.md section 7. The condition is read first, as part of
    ///      Checks: `isMet()` is `view`, so the call is a staticcall and cannot re-enter with an
    ///      effect. Status is then written to Filled before any token transfer, so a token that
    ///      re-enters `fill` on this id hits the status check and reverts. A condition that reverts
    ///      (for example a stale-price adapter) bubbles its own error, which is the clearer reason.
    function fill(uint256 id) external {
        Order memory o = orders[id];
        if (o.status != Status.Open) revert OrderNotOpen(id);
        if (!ICondition(o.condition).isMet()) revert ConditionNotMet(id);

        orders[id].status = Status.Filled;
        emit OrderFilled(id, msg.sender);

        _safeTransferFrom(o.tokenB, msg.sender, o.maker, o.amountB);
        _safeTransfer(o.tokenA, msg.sender, o.amountA);
    }

    /// @notice Cancel an open order and return the escrowed tokenA to its maker. Maker only.
    /// @dev The status check precedes the maker check, SPEC.md 2.1 ordering note, so a non-maker
    ///      cancelling a filled order gets `OrderNotOpen`, not `NotMaker`. The maker can always
    ///      cancel an open order, so funds are never stranded by a condition that never holds.
    function cancel(uint256 id) external {
        Order storage o = orders[id];
        if (o.status != Status.Open) revert OrderNotOpen(id);
        address maker = o.maker;
        if (msg.sender != maker) revert NotMaker(id, msg.sender);

        o.status = Status.Cancelled;
        emit OrderCancelled(id);

        _safeTransfer(o.tokenA, maker, o.amountA);
    }

    /// @notice Read an order. An id that was never issued reads as a zeroed order with status None.
    function getOrder(uint256 id) external view returns (Order memory) {
        return orders[id];
    }

    /// @dev SafeERC20-style wrapper, SPEC.md 5.1 as amended (A2), matching OpenZeppelin v5.0.0
    ///      `SafeERC20._callOptionalReturn`: the token reverts, bubble it; returns non-empty data
    ///      decoding to false, revert TransferFailed; returns empty or true, success. One call on
    ///      every path. Identical to the base escrow's wrapper.
    function _safeTransfer(address token, address to, uint256 value) private {
        (bool ok, bytes memory ret) =
            token.call(abi.encodeWithSelector(IERC20.transfer.selector, to, value));
        _checkResult(ok, ret, token);
    }

    /// @dev transferFrom counterpart of `_safeTransfer`. Same rules, one call.
    function _safeTransferFrom(address token, address from, address to, uint256 value) private {
        (bool ok, bytes memory ret) =
            token.call(abi.encodeWithSelector(IERC20.transferFrom.selector, from, to, value));
        _checkResult(ok, ret, token);
    }

    /// @dev Verdict on one token call. The assembly re-throws the returndata of a failed call
    ///      unchanged, the single bubbling exception the base escrow's SPEC.md section 8 permits.
    function _checkResult(bool ok, bytes memory ret, address token) private pure {
        if (!ok) {
            assembly {
                revert(add(ret, 0x20), mload(ret))
            }
        }
        if (ret.length != 0 && !abi.decode(ret, (bool))) revert TransferFailed(token);
    }
}
