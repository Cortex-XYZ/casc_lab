# Pyth integration

Pyth is the canonical pull oracle: prices update continuously off-chain, and a feed is written
on-chain only when an application submits the latest signed update and pays a small fee. The
value is fresh as of the moment of the call, which suits conditions that must hold at the exact
instant of settlement. Source:
[RedStone, push vs pull](https://blog.redstone.finance/2024/08/21/pull-oracles-vs-push-oracles/),
accessed 2026-07-24.

The flow follows `../../pull/`: fetch the signed `updateData` off-chain from Pyth's Hermes
service, pass it into the escrow call, forward the update fee, then read with a bounded age:

```solidity
interface IPyth {
    function getUpdateFee(bytes[] calldata updateData) external view returns (uint256 fee);
    function updatePriceFeeds(bytes[] calldata updateData) external payable;
    function getPriceNoOlderThan(bytes32 id, uint256 age)
        external view returns (PythStructs.Price memory price);
}

// getPriceNoOlderThan returns a struct, not a tuple:
//   struct Price { int64 price; uint64 conf; int32 expo; uint publishTime; }
// The value is fixed-point: the real price is price.price * 10**price.expo.
```

Two integration rules: query `getUpdateFee(updateData)` and forward exactly that as `msg.value`
rather than hardcoding a fee, and always read through `getPriceNoOlderThan` so a caller cannot
replay a stale signed update. Check the returned confidence interval `price.conf` where a wide
spread should block settlement. Sources:
[Pyth IPyth.sol](https://github.com/pyth-network/pyth-sdk-solidity/blob/main/IPyth.sol);
[Pyth Hermes](https://docs.pyth.network/price-feeds/how-pyth-works/hermes), accessed 2026-07-26.

Pyth leads on update latency and is the common choice for derivatives and perpetuals that need a
fresh price at the millisecond a position changes. For an escrow, choose Pyth when the release
condition is "true at the moment of fill" rather than "true as of the last update". Source:
[VanEck oracle comparison](https://www.vaneck.com/dk/en/blog/digital-assets/battle-of-the-oracles-comparating-leading-decentralized-oracle-networks/),
accessed 2026-07-24.

Not used by the base escrow. This is reference for a conditional variant.
