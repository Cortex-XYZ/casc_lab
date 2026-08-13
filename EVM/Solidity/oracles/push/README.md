# Push oracles

A push oracle writes values on-chain itself, on a schedule or when the value moves past a
deviation threshold. A reading contract just loads the value already sitting in storage. Source:
[RedStone, push vs pull](https://blog.redstone.finance/2024/08/21/pull-oracles-vs-push-oracles/),
accessed 2026-07-24.

For the escrow this is the shape when a condition tolerates data that is fresh "as of the last
update" rather than fresh "as of this block". Chainlink's data feeds are the canonical push
model: nodes post an update when the price deviates past a per-feed threshold or the heartbeat
elapses, whichever comes first (ETH/USD on Ethereum mainnet: 0.5% deviation, 3600-second
heartbeat), and the feed is readable by anyone. Source:
[Chainlink ETH/USD feed](https://data.chain.link/feeds/ethereum/mainnet/eth-usd), accessed
2026-07-26. See `../providers/chainlink/`.

Reading a pushed value inside a conditional `fill`:

```solidity
interface IPushFeed {
    // returns the latest posted answer and the time it was posted
    function latestRoundData() external view returns (
        uint80 roundId, int256 answer, uint256 startedAt, uint256 updatedAt, uint80 answeredInRound
    );
}

function _isMet(IPushFeed feed, int256 threshold, uint256 maxStale) internal view returns (bool) {
    (, int256 answer, , uint256 updatedAt, ) = feed.latestRoundData();
    require(block.timestamp - updatedAt <= maxStale, "stale price");   // staleness guard
    return answer >= threshold;
}
```

The staleness guard is not optional. A push feed can stop updating (an outage, a deviation that
never triggers), and a contract that reads `answer` without checking `updatedAt` will settle on
a stale price. Always bound the age of a pushed value against the freshness the condition needs.
