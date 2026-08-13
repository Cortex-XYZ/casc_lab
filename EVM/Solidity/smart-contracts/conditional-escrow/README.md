# Conditional escrow (oracle-gated variant)

A two-party ERC20 swap whose fill is gated on an external condition. A maker escrows tokenA, names
the tokenB amount required, and attaches a condition contract. A taker may fill only while the
condition holds; the maker may cancel before a fill and recover tokenA. The condition is the oracle
attachment point: a price threshold, a proof of reserve, a resolved event, or any predicate a
developer writes behind one interface.

This is the conditional member of the escrow family: the two-party swap is in `../escrow/`, the
one-sided deposit-release escrow in `../deposit-escrow/`, and the arbitrated milestone escrow in
`../arbitrated-escrow/`.

## The oracle seam

The escrow depends on one small interface and nothing else about oracles:

```solidity
interface ICondition {
    function isMet() external view returns (bool);
}
```

`fill` calls `isMet()` and settles only if it returns true. Everything oracle-specific lives in the
condition contract, so a developer brings any oracle by writing a contract that implements
`ICondition`. The customization menu, the provider adapters, the recipes, and the security checklist
are in `../../oracles/customization`. The reference adapter here,
`contract/PriceThresholdCondition.sol`, is the worked synchronous example: a price feed read with a
staleness bound, a decimals read, and sanity checks.

## Contents

- `contract/ConditionalEscrow.sol`: the escrow and the `ICondition` seam.
- `contract/PriceThresholdCondition.sol`: a reference condition, met when a Chainlink-style feed sits
  at or beyond a strike, with the mandatory guards.
- `SPEC.md`: the specification. Code is built against it.
- `tests/`: the Foundry suite (transition table, condition gating, edge cases, reentrancy,
  invariants) plus the adapter tests, with a mock condition and a mock aggregator.
- `tests/halmos/`: Halmos symbolic proofs of conservation, the condition gate, access control, and
  the absorbing states.

## Model

```mermaid
stateDiagram-v2
    [*] --> None
    None --> Open: create() with a condition
    Open --> Filled: fill() when ICondition.isMet()
    Open --> Cancelled: cancel() by maker
    Filled --> [*]
    Cancelled --> [*]
```

A fill whose condition is not met reverts and the order stays Open, fillable once the condition
holds. A condition that reverts (a stale-price adapter, say) bubbles its own error. Because the
maker can always cancel an open order, a condition that never holds cannot strand funds.

## Safety

Token handling, Checks-Effects-Interactions ordering, the observed-delta rule, and the
OpenZeppelin-matching SafeERC20 wrapper are inherited verbatim from the base escrow
(`../escrow/SPEC.md` sections 5, 7, 8). The condition is read as a staticcall before the status
write, so it cannot re-enter with an effect. See `SPEC.md` sections 7 and 8.

## Testing

```
forge test
forge coverage --report summary
```

The contract and the reference adapter are at 100% line, statement, branch, and function coverage.
The invariants (SPEC section 6) run as stateful fuzzing that toggles the condition across fills, and
the conservation, condition-gate, access-control, and absorbing-state properties are proven
symbolically with Halmos (`tests/halmos/`).

## Status

Reference implementation, iteration 2. Not deployed or third-party audited. Assessed against the
base escrow's standards (spec, tests, coverage, formal proofs), not a substitute for an independent
audit before real funds.
