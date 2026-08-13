# Oracle customization guide

For a library, the oracle is not one integration, it is an extension surface. This page documents
the full menu of what a developer can customize about oracle-driven settlement, the combinations
that make sense, and exactly how a developer adds or swaps one, so nobody has to change the escrow
to bring their own oracle.

Provider claims are summarized from public documentation, with sources listed at the end. Verify
against the provider's own docs and a security review before a deployment relies on any of it.

What is on this page:

1. The one extension point
2. Two condition shapes: synchronous read and asynchronous resolved
3. What you can condition on: data types
4. Provider landscape
5. Delivery models
6. The customization knobs
7. Combinations that make sense (recipes)
8. Choosing an oracle: a decision guide
9. How a developer adds a custom oracle
10. Security checklist
11. Sources

## 1. The one extension point

An oracle enters an escrow at a single place: a condition checked before funds move. The library
exposes that as one small, stable interface, and everything oracle-specific lives behind it.

```solidity
interface ICondition {
    function isMet() external view returns (bool);
}
```

A developer adds an oracle by writing a contract that implements `ICondition`. The escrow calls
`isMet()` and settles only if it returns true. The escrow never learns which provider, which feed,
or which rule is behind the answer. Everything else on this page is a choice made inside a condition
contract, not a change to the escrow.

```mermaid
flowchart LR
    F["escrow.fill(id)"] -->|"ICondition.isMet()"| S["condition contract"]
    S --> P1["price feed"]
    S --> P2["resolved event"]
    S --> P3["proof of reserve"]
```

This seam is implemented and tested in `../smart-contracts/conditional-escrow/`: the `ConditionalEscrow`
contract and the `PriceThresholdCondition` reference adapter, at 100% coverage with mutation and
Halmos proofs.

## 2. Two condition shapes: synchronous read and asynchronous resolved

Oracles split into two integration shapes, and the split decides how the condition is built. This is
the most important distinction on the page.

- **Synchronous read.** The value is already on-chain and can be read in the same call that settles.
  A price feed, a proof-of-reserve feed, or a stored TWAP all read this way. These fit `isMet() view`
  directly: the condition reads the value, applies its checks, and returns a boolean.
- **Asynchronous resolved.** The answer arrives later through a callback, so it cannot be read inside
  one settlement call. Randomness, an arbitrary API result, and an optimistic outcome all work this
  way: the condition contract sends a request, a network calls back with the result, the condition
  stores it as finalized, and only then does `isMet()` return true. The pattern is request, then
  callback writes the outcome, then settlement reads it.

A pull price feed (Pyth) sits between the two: the value is fetched off-chain, but the caller writes
it on-chain in the same transaction just before settling, so from the escrow's point of view it is a
synchronous read of a value the caller just refreshed.

## 3. What you can condition on: data types

An escrow release can turn on far more than a spot price.

| Data type | Example use | Shape | Where it comes from |
| --- | --- | --- | --- |
| Spot price | Release when ETH/USD is at or above a strike | Sync | Chainlink Data Feeds, Pyth, RedStone, API3, Chronicle |
| Time-weighted average price | Release on an average that resists one-block spikes | Sync | Uniswap V3 TWAP, provider TWAPs |
| FX, commodities, equities | Release on a currency rate or a stock, including 24/5 equity streams | Sync or pull | Chainlink Data Streams |
| Verifiable randomness | Pick a winner or a random settlement path | Async | Chainlink VRF |
| Arbitrary off-chain API or computation | Release on any web API result or a computed value | Async | Chainlink Functions |
| Proof of reserve or net asset value | Release only if a tokenized asset is fully backed | Sync | Chainlink Proof of Reserve |
| Event or subjective outcome | Release on "was the work delivered", "who won", a dispute | Async | UMA Optimistic Oracle, Tellor |

## 4. Provider landscape

Different providers make different trust and latency trade-offs. A condition contract wraps whichever
one fits.

| Provider | Model | Best for | Reader |
| --- | --- | --- | --- |
| Chainlink Data Feeds | Push (heartbeat plus deviation) | Broad DeFi price data, widest lending use | `AggregatorV3Interface.latestRoundData` |
| Chainlink Data Streams | Pull (signed low-latency reports) | Sub-second data, FX, commodities, equities | Verify a signed report, then read |
| Chainlink Functions | Async request to any API | Custom API data and off-chain computation | `sendRequest` then `fulfillRequest` callback |
| Chainlink VRF | Async randomness | Fair random selection | `requestRandomWords` then `fulfillRandomWords` |
| Chainlink Proof of Reserve | Push | Backing checks for tokenized assets | Feed read |
| Pyth | Pull (publisher-signed) | High-frequency data across 90+ chains | `IPyth.getPriceNoOlderThan` |
| RedStone | Push and pull (modular) | Long-tail assets, broad chain coverage | SDK or push feed |
| API3 | First-party (Airnode, dAPIs), OEV | First-party data, OEV recapture | dAPI proxy read |
| Chronicle | Push (verified) | High-value custody, MakerDAO lineage | Provider reader |
| UMA | Optimistic (assert and challenge) | Event outcomes, disputes, subjective claims | Assertion plus callback |
| Tellor | Optimistic | Permissionless reported data with a dispute window | Reporter read with staleness |

Others in the same space include Supra, Band, DIA, and Switchboard.

## 5. Delivery models

The delivery model decides who pays for freshness and whether the condition is a plain read.

- **Push.** The provider writes the value on-chain on a schedule or past a deviation threshold. The
  condition just reads it. Chainlink Data Feeds, Chronicle, RedStone push.
- **Pull.** The value updates off-chain and is written on-chain only when needed. The caller submits
  a signed update and pays a fee at settlement time. Pyth and Chainlink Data Streams pull.

- **First-party.** The data provider signs the response through their own node (API3 Airnode),
  removing a middle relayer. Same adapter pattern, different trust model.
- **Optimistic.** No live read. A proposer asserts an outcome with a bond, a challenge window opens,
  and the answer settles cheaply if unchallenged or escalates to a vote if disputed. UMA and Tellor.

## 6. The customization knobs

Inside a condition contract these are the settings a developer chooses. Each is independent, and a
condition can combine several.

- **Threshold and direction.** Release at or above, or at or below, a strike value.
- **Range.** Release only while a value sits inside a band, or outside it.
- **Staleness bound.** Reject a value older than a maximum age set against the feed's heartbeat. A
  missing staleness check is a documented cause of protocol-draining exploits.
- **Confidence interval.** Pyth returns a confidence spread with each price. Reject settlement when
  the spread is too wide for the decision.
- **Decimals normalization.** Read `decimals()` rather than assuming. ETH/USD uses 8, ETH/BTC uses
  18. Never hard-code.
- **TWAP window.** Condition on a time-weighted average over a chosen window to resist one-block
  manipulation, accepting that a longer window trades freshness for safety.
- **Multi-oracle aggregation.** Read several providers and take the median of at least three, which
  resists a single bad source better than an average.
- **Fallback oracle.** Fall back to a secondary provider when the primary is stale or reverts, using
  a try and catch around the primary read.
- **Circuit breaker.** Refuse to settle when two sources disagree beyond a set percentage, or when a
  value moves more than a historical norm in one block.
- **L2 sequencer uptime.** On a Layer 2, check the sequencer uptime feed before trusting a price, so
  a value that went stale during a sequencer outage cannot settle.
- **Sanity bounds.** Reject zero or negative answers, and reject values outside a plausible range.

- **Bond and challenge window.** For an optimistic outcome, set the bond that a proposer and disputer
  must post and the length of the challenge window.
- **Composition.** Combine conditions with AND, OR, or K-of-N. Each combinator is itself an
  `ICondition`.

## 7. Combinations that make sense (recipes)

A knob on its own is not a design. These are combinations that fit a real escrow use case. Each names
the shape, the provider, the knobs, and the non-negotiable guards.

- **Limit-order swap on a robust price.** Release a swap when a price crosses a strike.
  Chainlink Data Feed, synchronous. Knobs: threshold and direction, staleness bound, `decimals()`,
  reject zero or negative. On a Layer 2, add the sequencer uptime gate. The simplest safe recipe.
  Implemented and tested as `PriceThresholdCondition` in `../smart-contracts/conditional-escrow/`,
  including the staleness, sanity, and future-dated guards.

- **Precise settlement at the instant of fill.** The condition must hold exactly when settling, not
  as of the last push. Pyth, pull, synchronous after a same-transaction refresh. Knobs: forward the
  exact update fee, read through `getPriceNoOlderThan`, reject a wide confidence spread.

- **Manipulation-resistant price for a thin asset.** Resist flash-loan and one-block moves. A TWAP
  plus a median of at least three sources plus a circuit breaker that refuses to settle when sources
  deviate past a set percentage. Synchronous. This is the recipe for anything an attacker could push
  in a single block.

- **Delivery or milestone outcome.** Release when work is delivered, a subjective claim. UMA
  Optimistic Oracle, asynchronous: a party asserts "delivered" with a bond, the challenge window
  opens, and the condition finalizes on the result. Knobs: bond size, challenge window, escalation
  policy. This is also how the arbitrated variant's ERC-792 arbitrator can be backed.

- **Condition verifiable by a web API.** The release turns on something a web service knows: a
  shipment status, a service uptime, a sports result, a KYC pass. Chainlink Functions, asynchronous:
  the condition sends a request, the decentralized oracle network runs the fetch and computation and
  calls back, and the stored result gates settlement. Knobs: the request source, subscription, gas
  limit, and a sanity check on the returned value.

- **Randomized settlement.** A lottery escrow, a random winner, or a random release path. Chainlink
  VRF, asynchronous: request random words, receive them in the callback, settle on the stored value.
  Knobs: subscription, key hash, request confirmations, callback gas limit.

- **Backing-gated release.** Release only if a tokenized asset is fully backed. Chainlink Proof of
  Reserve, synchronous: require reserves at or above liabilities, with a staleness bound.

- **Resilient primary plus fallback.** Do not let a single feed outage strand settlement. Read the
  primary inside a try and catch; on a stale read or a revert, fall back to a secondary feed or a
  TWAP, each with its own staleness bound and a deviation guard between them. Synchronous.

- **Composed multi-condition.** A dated option is a price strike AND a date. A regulated release is a
  price AND a compliance check. A cautious price is two-of-three feeds agreeing. Each is an
  `AndCondition`, `OrCondition`, or K-of-N combinator wrapping other conditions, so complex logic is
  built from small tested pieces rather than one monolith.

## 8. Choosing an oracle: a decision guide

| Your release depends on | Use | Shape |
| --- | --- | --- |
| A live price, freshness-tolerant | Chainlink Data Feed | Sync |
| A live price, must be exact at settlement | Pyth (pull) | Sync after refresh |
| A live price on a thin or manipulable asset | TWAP plus median plus circuit breaker | Sync |
| Whether a tokenized asset is backed | Chainlink Proof of Reserve | Sync |
| An event verifiable by a web API | Chainlink Functions | Async |
| A subjective event or a dispute | UMA Optimistic Oracle | Async |
| Randomness | Chainlink VRF | Async |
| Staying live through a feed outage | Primary plus fallback composition | Sync |

## 9. How a developer adds a custom oracle

The recipe is the same for every provider:

1. Write a contract that implements `ICondition`.
2. Apply the knobs above (staleness, decimals, sanity, and any aggregation) and return the boolean.
3. Deploy it once per market, and point orders at its address.

A synchronous read (Chainlink-shaped), showing the mandatory guards. This is the shape of the tested
reference adapter in `../smart-contracts/conditional-escrow/contract/PriceThresholdCondition.sol`,
which adds the future-dated timestamp guard and reverts with named errors rather than strings.

```solidity
contract PriceThresholdCondition is ICondition {
    AggregatorV3Interface public immutable feed;
    int256 public immutable threshold;
    uint256 public immutable maxStaleness;

    function isMet() external view returns (bool) {
        (, int256 answer, , uint256 updatedAt, ) = feed.latestRoundData();
        require(answer > 0, "bad answer");                             // sanity bound
        require(block.timestamp - updatedAt <= maxStaleness, "stale"); // staleness bound
        return answer >= threshold;                                    // threshold and direction
    }
}
```

An asynchronous resolved condition (randomness, an API, or an optimistic outcome) has two parts: a
callback the oracle network calls, which stores the finalized result, and an `isMet()` that reads it.

```solidity
contract ResolvedCondition is ICondition {
    bool private finalized;
    bool private outcome;

    // Called by the oracle network when the request resolves. Access-controlled to the oracle.
    function onResolve(bool result) external onlyOracle {
        finalized = true;
        outcome = result;
    }

    function isMet() external view returns (bool) {
        require(finalized, "not resolved yet"); // cannot settle before the answer arrives
        return outcome;
    }
}
```

To bring an in-house or first-party oracle, implement the same interface over your own reader. There
is nothing to register and no permission to request; a condition is just a contract the order points
at.

## 10. Security checklist

Every condition that reads a live feed should, at minimum:

- Check `updatedAt` against a staleness bound tied to the heartbeat.
- Read `decimals()` rather than assuming.
- Reject zero and negative answers.
- On a Layer 2, gate on the sequencer uptime feed.
- Not rely on `answeredInRound`, which is deprecated and now equals `roundId`.
- For manipulation-sensitive decisions, prefer a TWAP or a median of several sources, and consider a
  circuit breaker on cross-source deviation. Price oracle manipulation is entry SC03 in the OWASP
  Smart Contract Top 10 for 2026.

Every asynchronous condition should:

- Access-control the callback so only the oracle network can write the outcome.
- Treat an unresolved request as not met, so settlement cannot happen before the answer arrives.
- Handle the request failing or never resolving, so funds are not stranded. Pair it with the escrow's
  own timeout path.

These settings separate a safe condition from one that settles on a bad number. The library's job is
to make each a small, testable choice inside a condition contract, and to keep the escrow itself out
of the oracle business entirely.

## 11. Sources

- Chainlink vs Pyth vs RedStone comparison, 2026:
  https://blog.redstone.finance/2026/03/30/blockchain-oracles-comparison-chainlink-vs-pyth-vs-redstone-2026/
- Chainlink services (Data Feeds, Data Streams, Functions, VRF, Automation, CCIP, Proof of Reserve):
  https://chain.link/
- Chainlink Functions (request and fulfill flow): https://docs.chain.link/chainlink-functions
- Chainlink VRF v2.5 (request and callback): https://docs.chain.link/vrf/v2-5/getting-started
- Pyth price-feed interface: https://github.com/pyth-network/pyth-sdk-solidity/blob/main/IPyth.sol
- API3 first-party oracles, Airnode, dAPIs, OEV: https://docs.api3.org/
- UMA Optimistic Oracle V3: https://docs.uma.xyz/developers/optimistic-oracle-v3
- Consuming Chainlink price feeds safely (staleness, decimals, sequencer, zero checks):
  https://0xmacro.com/blog/how-to-consume-chainlink-price-feeds-safely/
- OWASP Smart Contract Top 10, SC03 Price Oracle Manipulation, 2026:
  https://owasp.org/www-project-smart-contract-top-10/2026/en/src/SC03-price-oracle-manipulation.html
