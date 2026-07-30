// SPDX-License-Identifier: MIT
pragma solidity 0.8.36;

/// @title IEscrow
/// @notice The SPEC.md section 3 interface, and nothing else.
/// @dev This file is the only thing the suite knows about an implementation.
///      Both NaiveEscrow and CascEscrow are pointed at it by address. Neither is
///      imported by name anywhere under test/. That is what makes the O2.5
///      comparison a comparison of two implementations of one spec.
///
///      Two things here are NOT pinned by SPEC.md and were chosen to make the
///      suite compile. Both are reported, neither is invented quietly:
///
///      1. `Status` member ordering. SPEC.md section 2 names four states and 4.1
///         stores a `Status`, but no section assigns values. `None = 0` is forced:
///         4.2 makes id 0 the `None` sentinel and an unissued mapping entry reads
///         as zero. The order of the remaining three is not forced. Both
///         implementations MUST use this ordering or the suite decodes one of them
///         wrongly, silently.
///      2. `Order` field ordering. Taken verbatim from SPEC.md 4.1. It is a
///         storage layout there, and section 8 rule 2 requires NaiveEscrow to use a
///         different one (six slots, unpacked). `getOrder` returns `Order memory`,
///         so the ABI tuple order is what matters here, not the slot packing. The
///         two are free to differ. NaiveEscrow must return the fields in this
///         order regardless of how it stores them.
interface IEscrow {
    enum Status {
        None,
        Open,
        Filled,
        Cancelled
    }

    /// @dev Field order is SPEC.md 4.1. This is the ABI tuple, not a storage claim.
    struct Order {
        address maker;
        Status status;
        address tokenA;
        address tokenB;
        uint128 amountA;
        uint128 amountB;
    }

    /// @dev SPEC.md 3.1. `amountA` is the observed amount, not the requested one (5.2).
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

    /// @dev SPEC.md 3.2. All six. `AmountOverflow` was added to 3.2 by A12 and is
    ///      declared here for completeness only: the harness hooks arm and decode
    ///      reverts through the concrete implementation types, never through this
    ///      interface, so nothing in the suite reads these declarations. They exist so
    ///      this file is the section 3 interface and not a subset of it.
    error OrderNotOpen(uint256 id);
    error NotMaker(uint256 id, address caller);
    error ZeroAmount();
    error ZeroAddress();
    error TransferFailed(address token);
    error AmountOverflow();

    function create(address tokenA, address tokenB, uint128 amountA, uint128 amountB)
        external
        returns (uint256 id);

    function fill(uint256 id) external;

    function cancel(uint256 id) external;

    function getOrder(uint256 id) external view returns (Order memory);
}
