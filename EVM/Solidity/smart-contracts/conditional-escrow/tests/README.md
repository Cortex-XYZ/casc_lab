# Conditional escrow tests

- `ConditionalEscrow.t.sol`: the transition table (SPEC 2.1), the condition gate (met, not met, and
  a reverting condition that bubbles), named edge cases (zero amount, zero address including a zero
  condition, fee-on-transfer observed delta, full-fee zero delta, returns-nothing, returns-false,
  reverting-bubble, overflow), a reentrancy probe, and a fuzzed conservation check.
- `PriceThresholdCondition.t.sol`: the reference adapter. Both threshold directions, every guard
  (staleness, future-dated, missing, zero, and negative answers), the fresh-at-boundary case, and
  two end-to-end tests that drive a real escrow fill through the adapter over a mock feed.
- `ConditionalEscrowInvariants.t.sol`: the section 6 invariants as stateful fuzzing, with a handler
  that creates, fills, and cancels while toggling the condition so both fill paths run.
- `halmos/`: Halmos symbolic proofs. See `halmos/README.md`.
- `mocks/`: the adversarial ERC20s shared with the base escrow, plus `MockCondition` (a controllable
  `ICondition`) and `MockAggregator` (a controllable Chainlink-style feed).

```
forge test
forge coverage --report summary
```

The contract and the reference adapter are at 100% coverage on all four measures. Reentrancy uses a
purpose-built tokenB that re-enters `fill` on its transfer; CEI makes the re-entry hit the
`OrderNotOpen` check.
