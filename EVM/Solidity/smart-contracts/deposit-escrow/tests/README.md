# Deposit escrow tests

- `DepositEscrow.t.sol`: the transition table (SPEC 2.1), named edge cases (zero amount, zero
  address, deadline in the past, fee-on-transfer observed delta, full-fee zero delta,
  returns-nothing, returns-false, reverting-bubble, overflow), a reentrancy probe, and a fuzzed
  conservation check.
- `DepositEscrowInvariants.t.sol`: the section 6 invariants as stateful fuzzing, with a handler
  that opens, releases, refunds, claims, and warps time.
- `halmos/`: Halmos symbolic proofs. See `halmos/README.md`.
- `SUITE_STRENGTH.md`: mutation results (11 of 12 killed, the survivor an explained equivalent
  mutant), the evidence that the suite discriminates and not just covers.
- `mocks/`: the adversarial ERC20s, shared with the base escrow.

```
forge test
forge coverage --report summary
```

The contract is at 100% coverage on all four measures. Reentrancy uses a purpose-built token that
re-enters `release` on its payout; CEI makes the re-entry hit the `NotFunded` check.
