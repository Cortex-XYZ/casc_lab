# Pull oracles

A pull oracle keeps prices updating off-chain and writes one on-chain only at the instant an
application asks for it. The caller submits a signed price update, pays a small fee, and the
value is fresh as of that moment. Source:
[RedStone, push vs pull](https://blog.redstone.finance/2024/08/21/pull-oracles-vs-push-oracles/),
accessed 2026-07-24.

For the escrow this is the shape when a condition must be true at the exact moment of
settlement, not merely at the last scheduled update. Pyth is the canonical pull model. See
`../providers/pyth/`.

The flow differs from push in one structural way: the caller brings the data. A pull-based
conditional `fill` takes the signed update as a parameter, submits it to the oracle contract
(with the update fee as `msg.value`), then reads the freshly written price:

```solidity
interface IPullOracle {
    function updatePriceFeeds(bytes[] calldata updateData) external payable;
    function getPriceNoOlderThan(bytes32 id, uint256 maxAge)
        external view returns (int64 price, uint64 conf, int32 expo, uint256 publishTime);
}

function fillConditional(uint256 id, bytes[] calldata priceUpdate) external payable {
    Order memory o = orders[id];
    if (o.status != Status.Open) revert OrderNotOpen(id);

    oracle.updatePriceFeeds{value: msg.value}(priceUpdate);       // caller pays the update fee
    (int64 price, , , ) = oracle.getPriceNoOlderThan(FEED_ID, 60); // fresh within 60s, else revert
    if (price < threshold) revert ConditionNotMet(id);

    orders[id].status = Status.Filled;
    // ... effects and interactions
}
```

`IPullOracle` above is a generic illustration. A concrete provider differs in the read shape:
Pyth's `getPriceNoOlderThan` returns a `PythStructs.Price` struct rather than the flat tuple
here. See `../providers/pyth/` for the exact interface.

Two things a pull integration must get right: forward the exact update fee (query it from the
oracle rather than hardcoding), and bound the age with a "no older than" read so a caller cannot
submit a stale signed update. The confidence interval the oracle returns alongside the price is
also worth checking for conditions where a wide spread should block settlement.
