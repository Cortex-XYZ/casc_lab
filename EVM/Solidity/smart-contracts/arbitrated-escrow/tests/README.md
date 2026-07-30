# Arbitrated escrow tests

- `ArbitratedEscrow.t.sol`: the transition table (SPEC 2.1), the dispute and ruling paths (payee,
  payer, refuse-to-arbitrate, partial-release remainder), the dispute-timeout refund, the
  compliance gate, edge cases (no milestones, zero amount, zero address, deadline in the past, sum
  overflow, fee-on-transfer scaling, full-fee zero delta, inflating overflow, returns-nothing,
  returns-false, reverting-bubble), a reentrancy probe, and a fuzzed conservation check across all
  three rulings.
- `ArbitratedEscrowInvariants.t.sol`: the section 6 invariants as stateful fuzzing, with a handler
  that opens, releases, claims, disputes, rules, times out, and warps.
- `halmos/`: Halmos symbolic proofs. See `halmos/README.md`.
- `SUITE_STRENGTH.md`: mutation results (14 of 14 killed), the evidence that the suite
  discriminates and not just covers.
- `mocks/`: the adversarial ERC20s (shared with the base escrow), plus `MockArbitrator` (a
  controllable ERC-792 arbitrator) and `MockCompliance` (an allowlist gate).

```
forge test
forge coverage --report summary
```

The contract is at 100% coverage on all four measures. Reentrancy uses a token that re-enters
`claimRemainder` on its payout; CEI makes the re-entry hit the status check.
