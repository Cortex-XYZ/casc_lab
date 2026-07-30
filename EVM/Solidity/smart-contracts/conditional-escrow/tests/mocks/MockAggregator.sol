// SPDX-License-Identifier: MIT
pragma solidity 0.8.36;

/// @title MockAggregator
/// @notice A controllable Chainlink-style price feed for testing PriceThresholdCondition. `answer`
///         and `updatedAt` are settable so a test can drive the met, not-met, stale, future-dated,
///         and non-positive branches. `decimals` is settable so the adapter's `decimals()` read is
///         exercised.
contract MockAggregator {
    int256 public answer;
    uint256 public updatedAt;
    uint8 private _decimals = 8;

    function set(int256 answer_, uint256 updatedAt_) external {
        answer = answer_;
        updatedAt = updatedAt_;
    }

    function setDecimals(uint8 decimals_) external {
        _decimals = decimals_;
    }

    function decimals() external view returns (uint8) {
        return _decimals;
    }

    function latestRoundData()
        external
        view
        returns (uint80, int256, uint256, uint256, uint80)
    {
        // roundId, answer, startedAt, updatedAt, answeredInRound
        return (1, answer, updatedAt, updatedAt, 1);
    }
}
