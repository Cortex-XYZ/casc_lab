# Chainlink integration

Chainlink data feeds are the canonical push oracle: nodes post a new answer when the price
deviates past a per-feed threshold or a maximum time (the heartbeat) elapses, whichever comes
first, and any contract reads the latest posted value from storage. The thresholds are set per
feed; ETH/USD on Ethereum mainnet uses a 0.5% deviation and a 3600-second heartbeat. Sources:
[Chainlink, decentralized data model](https://docs.chain.link/architecture-overview/architecture-decentralized-model);
[Chainlink ETH/USD feed](https://data.chain.link/feeds/ethereum/mainnet/eth-usd), accessed
2026-07-26.

Reading a feed uses the `AggregatorV3Interface` and the pattern in `../../push/`:

```solidity
interface AggregatorV3Interface {
    function latestRoundData() external view returns (
        uint80 roundId, int256 answer, uint256 startedAt, uint256 updatedAt, uint80 answeredInRound
    );
    function decimals() external view returns (uint8);
}
```

For an escrow condition, read `latestRoundData`, reject a stale `updatedAt` against the
freshness the condition needs, and scale by `decimals()` before comparing to a threshold.
(`answeredInRound` is deprecated in Chainlink's current docs; a fresh read relies on `updatedAt`,
not that field.) Feed addresses are per chain and per pair; take them from the Chainlink feed
registry for the target network rather than hardcoding an address seen elsewhere.

Chainlink leads on total value secured, integration count, and breadth (it also offers CCIP and
Proof of Reserve). It is the default choice when a condition tolerates last-update freshness and
you want the widest network coverage. Source:
[VanEck oracle comparison](https://www.vaneck.com/dk/en/blog/digital-assets/battle-of-the-oracles-comparating-leading-decentralized-oracle-networks/),
accessed 2026-07-24.

Not used by the base escrow. This is reference for a conditional variant.
