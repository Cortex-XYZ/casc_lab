// SPDX-License-Identifier: MIT
pragma solidity 0.8.36;

/// @title CascEscrow
/// @author CASC Escrow, iteration 1
/// @notice Two-party ERC20 swap with maker-side escrow. The maker deposits tokenA and
///         names the tokenB amount required; a taker pays tokenB to the maker and
///         receives the escrowed tokenA; the maker may cancel before a fill.
/// @dev The optimized implementation. It differs from NaiveEscrow only in style and
///      layout, never in behaviour or safety: same state machine, same token class,
///      same observed-delta rule (SPEC.md 5.2), same CEI ordering (7), same bubbling
///      wrapper (5.1 as amended by A2 and A11). Both run against one frozen test
///      suite, which is what makes the O2.5 comparison a comparison of styles.
///
///      No oracle, arbiter, fee, partial fill, admin, upgrade or pause. There is no
///      privileged address in this contract, which is why SPEC.md section 1 disposes
///      the EthTrust least-privilege requirements as Not Applicable.

/// @dev Minimal EIP-20 surface. Used to build calldata for the wrapper and to read
///      balances for the observed-delta rule.
interface IERC20 {
    function transfer(address to, uint256 value) external returns (bool);
    function transferFrom(address from, address to, uint256 value) external returns (bool);
    function balanceOf(address who) external view returns (uint256);
}

contract CascEscrow {
    /// @notice Order lifecycle. Filled and Cancelled are absorbing.
    /// @dev Values are normative, SPEC.md 4.1 as amended (A5). None is 0, so an
    ///      unissued order reads as None without a separate existence flag.
    enum Status {
        None,
        Open,
        Filled,
        Cancelled
    }

    /// @notice An order. Field order is normative for both the ABI tuple returned by
    ///         `getOrder` and, here, for the storage layout.
    /// @dev Four slots, SPEC.md 4.1, and four is the floor for three addresses, two
    ///      amounts and a status:
    ///        slot 0  maker (160) + status (8), 88 bits free
    ///        slot 1  tokenA (160), 96 bits free
    ///        slot 2  tokenB (160), 96 bits free
    ///        slot 3  amountA (128) + amountB (128), full
    ///      `uint128` rather than `uint96` is deliberate. `uint96` would pack into
    ///      three slots and remove one cold SLOAD, worth 8,100 gas on Monad, but it
    ///      caps near 7.9e28 and would exclude real deployed tokens. SPEC.md 4.1
    ///      records that trade and rejects it.
    struct Order {
        address maker;
        Status status;
        address tokenA;
        address tokenB;
        uint128 amountA;
        uint128 amountB;
    }

    /// @notice SPEC.md 3.1. One event per transition, no exceptions (O1.10).
    /// @dev `amountA` is the observed amount, not the requested amount. See 5.2.
    event OrderCreated(
        uint256 indexed id,
        address indexed maker,
        address indexed tokenA,
        address tokenB,
        uint128 amountA,
        uint128 amountB
    );
    event OrderFilled(uint256 indexed id, address indexed taker);
    event OrderCancelled(uint256 indexed id);

    /// @notice SPEC.md 3.2.
    error OrderNotOpen(uint256 id);
    error NotMaker(uint256 id, address caller);
    error ZeroAmount();
    error ZeroAddress();
    error TransferFailed(address token);
    error AmountOverflow();

    /// @dev SPEC.md 4.2. A mapping, never an array. Mapping access cost does not
    ///      depend on how many keys exist, so `fill` costs the same at one order and
    ///      at ten thousand. An array would break that, and O2.4 is the regression
    ///      guard on this one sentence.
    mapping(uint256 => Order) private orders;

    /// @dev Monotonic. The first issued id is 1; id 0 is the None sentinel and is
    ///      never issued.
    uint256 private nextId;

    /// @notice Escrow tokenA and open an order for tokenB.
    /// @dev Records the observed balance delta rather than the requested amount
    ///      (SPEC.md 5.2). Recording the requested amount is a fund-loss bug under
    ///      fee-on-transfer tokens, not a documentation gap: the order would claim
    ///      more than arrived and the shortfall would be paid out of another maker's
    ///      escrow in the same token. The cost is two `balanceOf` calls on `create`
    ///      only; `fill` and `cancel` are untouched.
    /// @param tokenA Token escrowed by the maker.
    /// @param tokenB Token the taker must supply.
    /// @param amountA Amount of tokenA to pull from the maker.
    /// @param amountB Amount of tokenB the taker must pay.
    /// @return id The new order id.
    function create(address tokenA, address tokenB, uint128 amountA, uint128 amountB)
        external
        returns (uint256 id)
    {
        if (amountA == 0 || amountB == 0) revert ZeroAmount();
        if (tokenA == address(0) || tokenB == address(0)) revert ZeroAddress();

        uint256 balanceBefore = IERC20(tokenA).balanceOf(address(this));
        _safeTransferFrom(tokenA, msg.sender, address(this), amountA);
        uint256 delta = IERC20(tokenA).balanceOf(address(this)) - balanceBefore;
        if (delta == 0) revert ZeroAmount();
        // SPEC.md 5.2 as amended (A12). Checked explicitly rather than left to a silent
        // storage cast: truncation would make the stored amount depend on the storage
        // width instead of the spec, and would let two implementations diverge on one
        // input. The check is what makes the cast below provably exact.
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
            amountB: amountB
        });

        emit OrderCreated(id, msg.sender, tokenA, tokenB, observed, amountB);
    }

    /// @notice Fill an open order: pay tokenB to the maker, receive the escrowed
    ///         tokenA.
    /// @dev Checks-Effects-Interactions, SPEC.md section 7, and the order is
    ///      normative. Status is written to Filled before any external call, so a
    ///      token that re-enters `fill` on this id hits the status check and reverts
    ///      `OrderNotOpen`. Re-entering on a different id is an ordinary fill of an
    ///      ordinary order and harms nothing, because accounting is per-order and
    ///      per-token. A mutex would add nothing that the status write does not
    ///      already do, and would cost 683 gas transient or 11,151 in storage on
    ///      Monad (F4).
    ///
    ///      Every field is needed here, so the whole order is copied to memory in one
    ///      pass over its four slots.
    function fill(uint256 id) external {
        Order memory o = orders[id];
        if (o.status != Status.Open) revert OrderNotOpen(id);

        orders[id].status = Status.Filled;
        emit OrderFilled(id, msg.sender);

        _safeTransferFrom(o.tokenB, msg.sender, o.maker, o.amountB);
        _safeTransfer(o.tokenA, msg.sender, o.amountA);
    }

    /// @notice Cancel an open order and return the escrowed tokenA to its maker.
    /// @dev The status check precedes the maker check, SPEC.md 2.1 ordering note, and
    ///      that order is normative rather than incidental. A non-maker cancelling a
    ///      filled order gets `OrderNotOpen`, not `NotMaker`, so the contract does not
    ///      leak whether an id exists to a caller with no business knowing.
    ///
    ///      Unlike `fill`, this reads only the slots it needs. tokenB lives alone in
    ///      slot 2 and a cancel never uses it, so slot 2 is never touched: one cold
    ///      SLOAD avoided, 8,100 gas on Monad (F2).
    function cancel(uint256 id) external {
        Order storage o = orders[id];

        if (o.status != Status.Open) revert OrderNotOpen(id);
        address maker = o.maker; // slot 0 again, warm
        if (msg.sender != maker) revert NotMaker(id, msg.sender);

        o.status = Status.Cancelled;
        emit OrderCancelled(id);

        _safeTransfer(o.tokenA, maker, o.amountA);
    }

    /// @notice Read an order. An id that was never issued reads as a zeroed order with
    ///         status None.
    /// @dev Between the status write and the token movements in `fill`, this returns
    ///      Filled while transfers are still pending. That read-only reentrancy window
    ///      is inherent to CEI and is disclosed in SPEC.md section 7 rather than
    ///      claimed away.
    function getOrder(uint256 id) external view returns (Order memory) {
        return orders[id];
    }

    /// @dev SafeERC20-style wrapper, SPEC.md 5.1 as amended (A2), matching the
    ///      behaviour of OpenZeppelin v5.0.0 `SafeERC20._callOptionalReturn`:
    ///      - the token reverts: bubble its revert data unchanged;
    ///      - it returns non-empty data that decodes to false: revert TransferFailed;
    ///      - it returns empty data or true: success.
    ///
    ///      The token is called exactly once, on every path, success or failure.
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

    /// @dev Verdict on one token call. The assembly block is the single exception
    ///      permitted by SPEC.md section 8 rule 6 as amended (A11): Solidity cannot
    ///      re-throw arbitrary revert data, and 5.1 makes bubbling normative. It does
    ///      nothing but re-throw the returndata of the failed call. Re-issuing the
    ///      call instead would be a different execution, not a replay, and would hand
    ///      a re-entering token a second entry point.
    function _checkResult(bool ok, bytes memory ret, address token) private pure {
        if (!ok) {
            assembly {
                revert(add(ret, 0x20), mload(ret))
            }
        }
        if (ret.length != 0 && !abi.decode(ret, (bool))) revert TransferFailed(token);
    }
}
