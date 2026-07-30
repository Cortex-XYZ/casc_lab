# Oracles

## This escrow needs no oracle

The escrow in `../smart-contracts/escrow/` uses no oracle, and that is a design fact worth
stating plainly. Both parties bring their own tokens and agree the ratio at `create` time:
the maker fixes `amountA` and `amountB`, and a taker either accepts that ratio by calling
`fill` or does not. There is no external price, no external event, and nothing off-chain the
contract must learn before it can settle. Adding an oracle would add a trust assumption and a
failure mode for no behavior the contract needs.

So this folder is not integration you must do to use the base escrow. It is the reference for the
oracle-gated variant and how a developer plugs an oracle in. For the full customization menu, the
provider adapters, the recipes, and the security checklist, see
[CUSTOMIZATION.md](CUSTOMIZATION.md).

## Where an oracle attaches: the conditional escrow

An oracle enters the moment release depends on a condition the contract cannot check itself, for
example releasing only if a price crosses a threshold. That variant is built, in
`../smart-contracts/conditional-escrow/`: its `fill` reads the order, checks the status, then checks
a condition through the `ICondition` seam before settling.

```solidity
function fill(uint256 id) external {
    Order memory o = orders[id];
    if (o.status != Status.Open) revert OrderNotOpen(id);
    if (!ICondition(o.condition).isMet()) revert ConditionNotMet(id);  // <- the oracle plugs in here
    orders[id].status = Status.Filled;
    // ... effects and interactions as before
}
```

`ICondition.isMet` is where a price feed, a proof, or a dispute resolution is read. The two ways
to supply that value are push and pull.

## Push versus pull

The distinction changes who pays and how fresh the data is. Sources:
[RedStone, push vs pull](https://blog.redstone.finance/2024/08/21/pull-oracles-vs-push-oracles/);
[VanEck oracle comparison](https://www.vaneck.com/dk/en/blog/digital-assets/battle-of-the-oracles-comparating-leading-decentralized-oracle-networks/),
both accessed 2026-07-24.

| | Push (`push/`) | Pull (`pull/`) |
| --- | --- | --- |
| Who writes on-chain | The oracle, on a schedule or a deviation threshold | The caller, at the instant the value is needed |
| Who pays the update | Amortized across all readers | The caller who pulls |
| Freshness | As of the last scheduled update | As of the moment of the call |
| Reading contract | Reads a value already stored on-chain | Submits a signed update, then reads it |

```mermaid
flowchart LR
    subgraph Push
      direction LR
      O1["oracle writes on a schedule"] --> R1["condition reads the stored value"]
    end
    subgraph Pull
      direction LR
      C1["caller submits a signed update"] --> R2["condition reads it in the same tx"]
    end
```

Push suits a threshold that does not need sub-block freshness. Pull suits a condition that must
be true at the exact moment of settlement. For an escrow, the choice follows the condition: a
"price above X any time today" release is push-shaped; a "price at the instant of fill" release
is pull-shaped.

See `push/`, `pull/`, and `providers/` for the concrete integrations. For dispute resolution
specifically, the relevant pattern is optimistic, covered in `providers/` under UMA.

## Built

Two family members touch oracles. The price-conditional swap is built, in
`../smart-contracts/conditional-escrow/`, with the `ICondition` seam and a tested price-threshold
adapter. The arbitrated (milestone) variant, in `../smart-contracts/arbitrated-escrow/`, resolves
disputes through a pluggable ERC-792 arbitrator, which a UMA optimistic oracle can back. The base
escrow stays oracle-free by design. See [CUSTOMIZATION.md](CUSTOMIZATION.md) for the full guide, and
`push/`, `pull/`, and `providers/` for the per-model integration notes.
