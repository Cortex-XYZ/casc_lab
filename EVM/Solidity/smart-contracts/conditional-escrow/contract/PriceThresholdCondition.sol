// SPDX-License-Identifier: MIT
pragma solidity 0.8.36;

import {ICondition} from "./ConditionalEscrow.sol";

/// @dev The read surface of a Chainlink-style push price feed (AggregatorV3Interface), reduced to
///      the two functions this adapter needs. Source: Chainlink Data Feeds. Any feed with this shape
///      works: a Chainlink aggregator, a RedStone push feed, or an adapter that normalizes another
///      provider to it.
interface IAggregatorV3 {
    function latestRoundData()
        external
        view
        returns (uint80 roundId, int256 answer, uint256 startedAt, uint256 updatedAt, uint80 answeredInRound);
    function decimals() external view returns (uint8);
}

/// @title PriceThresholdCondition
/// @author CASC Escrow
/// @notice A reference `ICondition` that is met when a push price feed sits at or beyond a strike.
///         This is the synchronous, read-only oracle shape: the value is already on-chain, so
///         `isMet()` reads it in the same call that settles. It is the worked example behind the
///         "limit-order swap on a robust price" recipe in oracles/customization.
/// @dev Carries the mandatory guards a live feed read needs, each documented in the security
///      checklist: a staleness bound, a sanity bound on the answer, and rejection of a future-dated
///      or missing timestamp. The threshold is expressed in the feed's own units; `feedDecimals`
///      exposes the feed's `decimals()` so an integrator sets the strike in the right scale rather
///      than assuming. A Layer 2 deployment should compose this with a sequencer-uptime check; that
///      is a separate condition combined with AND, kept out of this single-feed adapter on purpose.
contract PriceThresholdCondition is ICondition {
    /// @notice Met when the price is at or above the strike (AtOrAbove) or at or below it (AtOrBelow).
    enum Direction {
        AtOrAbove,
        AtOrBelow
    }

    IAggregatorV3 public immutable feed;
    int256 public immutable threshold;
    Direction public immutable direction;
    uint256 public immutable maxStaleness;
    uint8 public immutable feedDecimals;

    error ZeroFeed();
    error ZeroStaleness();
    error StalePrice(uint256 updatedAt, uint256 nowTs);
    error BadAnswer(int256 answer);

    /// @param feed_ The price feed to read.
    /// @param threshold_ Strike in the feed's own units (see `feedDecimals`).
    /// @param direction_ Whether the condition is met at or above, or at or below, the strike.
    /// @param maxStaleness_ Maximum age in seconds of the feed's answer. Set it against the feed's
    ///        heartbeat; a value of zero is rejected because it would reject every real answer.
    constructor(address feed_, int256 threshold_, Direction direction_, uint256 maxStaleness_) {
        if (feed_ == address(0)) revert ZeroFeed();
        if (maxStaleness_ == 0) revert ZeroStaleness();
        feed = IAggregatorV3(feed_);
        threshold = threshold_;
        direction = direction_;
        maxStaleness = maxStaleness_;
        feedDecimals = IAggregatorV3(feed_).decimals();
    }

    /// @notice True when the feed's latest answer satisfies the strike, subject to the guards.
    /// @dev Reverts rather than returning false on an unusable feed (stale, future-dated, or a
    ///      non-positive answer), so a fill fails with a clear reason instead of settling on bad
    ///      data. `answeredInRound` is not read: it is deprecated and now equals `roundId`.
    function isMet() external view returns (bool) {
        (, int256 answer,, uint256 updatedAt,) = feed.latestRoundData();
        if (answer <= 0) revert BadAnswer(answer);
        // Reject a missing, future-dated, or stale timestamp. The future-dated check also guards the
        // subtraction below against underflow.
        if (updatedAt == 0 || block.timestamp < updatedAt || block.timestamp - updatedAt > maxStaleness)
        {
            revert StalePrice(updatedAt, block.timestamp);
        }
        return direction == Direction.AtOrAbove ? answer >= threshold : answer <= threshold;
    }
}
