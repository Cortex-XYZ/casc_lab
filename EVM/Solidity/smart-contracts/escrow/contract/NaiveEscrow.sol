// SPDX-License-Identifier: MIT
pragma solidity 0.8.36;

/// @title NaiveEscrow
/// @author CASC Escrow, iteration 1
/// @notice The style baseline for O2.5. It implements SPEC.md exactly and differs
///         from CascEscrow only in the ways SPEC.md section 8 freezes: unpacked
///         storage one field per slot, `require` strings instead of custom errors,
///         `public` entry points, and no assembly beyond the single revert-bubbling
///         block section 8 rule 6 permits.
/// @dev This is a style baseline, not a security baseline. Same behaviour, same
///      security, same observed-delta rule (SPEC.md 5.2), same CEI ordering (7),
///      same bubbling wrapper (5.1). If it were less safe than CascEscrow the O2.5
///      comparison would measure safety and be worthless.
///
///      Frozen on commit. SPEC.md section 8 freezes the rules; CLAUDE.md freezes
///      this artifact. Once committed it is never edited again. A real fix here is a
///      spec bug that changes both implementations, not a local patch.

/// @dev Standard EIP-20 surface. Return-value form, used to build the low-level
///      calldata and to read balances for the observed-delta rule.
interface IToken {
    function transfer(address to, uint256 value) external returns (bool);
    function transferFrom(address from, address to, uint256 value) external returns (bool);
    function balanceOf(address who) external view returns (uint256);
}

contract NaiveEscrow {
    /// @notice Order lifecycle. Values are fixed by SPEC.md 4.1 as amended (A5):
    ///         None is 0, so an unissued order reads as None.
    enum Status {
        None,
        Open,
        Filled,
        Cancelled
    }

    /// @notice The tuple returned by `getOrder`. Shape and field order are normative
    ///         per SPEC.md 4.1 as amended, and are independent of how the order is
    ///         stored. Amounts are `uint128` here to match the interface; storage
    ///         holds them as `uint256` per section 8 rule 2.
    struct Order {
        address maker;
        Status status;
        address tokenA;
        address tokenB;
        uint128 amountA;
        uint128 amountB;
    }

    /// @notice Storage layout, SPEC.md section 8 rule 2. One field per slot, six
    ///         slots, amounts as `uint256`. The field order below is chosen so no two
    ///         fields share a slot: three addresses cannot pack with each other, the
    ///         two `uint256` amounts each fill a slot, and `status` lands alone in the
    ///         sixth. This is the unpacked baseline CascEscrow's four packed slots are
    ///         measured against.
    struct StoredOrder {
        address maker; //   slot 0
        address tokenA; //  slot 1
        address tokenB; //  slot 2
        uint256 amountA; // slot 3
        uint256 amountB; // slot 4
        Status status; //   slot 5
    }

    /// @notice SPEC.md 3.1. `amountA` is the observed amount, not the requested one.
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

    /// @dev SPEC.md 4.2. Mapping, not an array: fill cost does not grow with the book.
    mapping(uint256 => StoredOrder) private orders;

    /// @dev Monotonic. First issued id is 1. Id 0 is the None sentinel and is never
    ///      issued.
    uint256 private nextId;

    /// @notice Escrow tokenA and post an order for tokenB.
    /// @dev Records the observed balance delta, not the requested amount (SPEC.md
    ///      5.2). Recording the requested amount is a real fund-loss bug under
    ///      fee-on-transfer tokens: the order would claim more than arrived and the
    ///      shortfall would be paid out of another maker's escrow in the same token.
    /// @param tokenA Token escrowed by the maker.
    /// @param tokenB Token the taker must supply.
    /// @param amountA Amount of tokenA to pull from the maker.
    /// @param amountB Amount of tokenB the taker must pay.
    /// @return id The new order id.
    function create(address tokenA, address tokenB, uint128 amountA, uint128 amountB)
        public
        returns (uint256 id)
    {
        require(amountA != 0 && amountB != 0, "ZERO_AMOUNT");
        require(tokenA != address(0) && tokenB != address(0), "ZERO_ADDRESS");

        uint256 balanceBefore = IToken(tokenA).balanceOf(address(this));
        _safeTransferFrom(tokenA, msg.sender, address(this), amountA);
        uint256 balanceAfter = IToken(tokenA).balanceOf(address(this));
        uint256 observed = balanceAfter - balanceBefore;
        require(observed != 0, "ZERO_AMOUNT");
        // SPEC.md 5.2 as amended (A12). This contract stores the amount as uint256 and
        // narrows only in getOrder, so without the check it would truncate in a
        // different place than CascEscrow does, and the two would disagree on the same
        // input. Both check here, before storing, and store the identical value.
        require(observed <= type(uint128).max, "AMOUNT_OVERFLOW");

        nextId = nextId + 1;
        id = nextId;

        StoredOrder storage o = orders[id];
        o.maker = msg.sender;
        o.tokenA = tokenA;
        o.tokenB = tokenB;
        o.amountA = observed;
        o.amountB = amountB;
        o.status = Status.Open;

        // The AMOUNT_OVERFLOW check above bounds observed at type(uint128).max, so this
        // cast is exact rather than merely expected to be.
        // forge-lint: disable-next-line(unsafe-typecast)
        emit OrderCreated(id, msg.sender, tokenA, tokenB, uint128(observed), amountB);
    }

    /// @notice Fill an open order. The caller pays tokenB to the maker and receives
    ///         the escrowed tokenA.
    /// @dev Checks-Effects-Interactions, SPEC.md section 7. Status is written to
    ///      Filled before any external call, so a token that re-enters `fill` on this
    ///      id hits the status check and reverts. No mutex is needed or wanted.
    function fill(uint256 id) public {
        StoredOrder storage o = orders[id];
        require(o.status == Status.Open, "ORDER_NOT_OPEN");

        o.status = Status.Filled;
        emit OrderFilled(id, msg.sender);

        _safeTransferFrom(o.tokenB, msg.sender, o.maker, o.amountB);
        _safeTransfer(o.tokenA, msg.sender, o.amountA);
    }

    /// @notice Cancel an open order and recover the escrowed tokenA.
    /// @dev The status check precedes the maker check, SPEC.md 2.1 ordering note. A
    ///      non-maker calling cancel on a filled order gets ORDER_NOT_OPEN, not
    ///      NOT_MAKER, so the contract does not leak whether an id exists to a caller
    ///      with no business knowing.
    function cancel(uint256 id) public {
        StoredOrder storage o = orders[id];
        require(o.status == Status.Open, "ORDER_NOT_OPEN");
        require(msg.sender == o.maker, "NOT_MAKER");

        o.status = Status.Cancelled;
        emit OrderCancelled(id);

        _safeTransfer(o.tokenA, o.maker, o.amountA);
    }

    /// @notice Read an order. An id that was never issued reads as a zeroed order
    ///         with status None.
    function getOrder(uint256 id) public view returns (Order memory) {
        StoredOrder storage o = orders[id];
        // amountA was bounded at type(uint128).max by the AMOUNT_OVERFLOW check in
        // create, and amountB was written from a uint128, so neither cast truncates.
        // forge-lint: disable-next-line(unsafe-typecast)
        return Order({
            maker: o.maker,
            status: o.status,
            tokenA: o.tokenA,
            tokenB: o.tokenB,
            amountA: uint128(o.amountA),
            amountB: uint128(o.amountB)
        });
    }

    /// @dev SafeERC20-style wrapper, SPEC.md 5.1 as amended (A2), matching the
    ///      behaviour of OpenZeppelin v5.0.0 `SafeERC20._callOptionalReturn`:
    ///      - the token reverts: bubble its revert data unchanged;
    ///      - it returns non-empty data that decodes to false: revert TRANSFER_FAILED;
    ///      - it returns empty data or true: success.
    ///
    ///      The token is called exactly once, on every path, success or failure.
    function _safeTransfer(address token, address to, uint256 value) private {
        (bool ok, bytes memory ret) =
            token.call(abi.encodeWithSelector(IToken.transfer.selector, to, value));
        _checkResult(ok, ret);
    }

    /// @dev transferFrom counterpart of `_safeTransfer`. Same rules, one call.
    function _safeTransferFrom(address token, address from, address to, uint256 value) private {
        (bool ok, bytes memory ret) =
            token.call(abi.encodeWithSelector(IToken.transferFrom.selector, from, to, value));
        _checkResult(ok, ret);
    }

    /// @dev Verdict on one token call. The assembly block is the single exception
    ///      permitted by SPEC.md section 8 rule 6: Solidity cannot re-throw arbitrary
    ///      revert data, and 5.1 makes bubbling normative. It does nothing but
    ///      re-throw the returndata of the failed call. Re-issuing the call instead
    ///      would be a different execution, not a replay, and would hand a re-entering
    ///      token a second entry point.
    function _checkResult(bool ok, bytes memory ret) private pure {
        if (!ok) {
            assembly {
                revert(add(ret, 0x20), mload(ret))
            }
        }
        require(ret.length == 0 || abi.decode(ret, (bool)), "TRANSFER_FAILED");
    }
}
