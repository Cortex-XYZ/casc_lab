# Suite strength: differential and mutation

Measured 2026-07-23. Monad Foundry `v1.7.1-monad-v1.0.0`.

The coverage note in `../performance/` says in its own words that 100 percent coverage proves
every branch executed, not that any assertion would have failed had the branch behaved
differently. Until this file the
evidence that the suite discriminates was two anecdotes, A10 and A12, both caught by a human
reading code rather than by a red test. This file replaces the anecdotes with two measurements:
a differential test that runs both implementations on identical input, and a mutation run that
injects bugs and checks the suite kills them.

Neither touches a frozen file. The differential test is a new file. Mutation applies each change
to a working copy and reverts it; `git diff` over `src/` is empty before and after.

## Differential test

`test/EscrowDifferential.t.sol`. Both implementations run on identical input, and the test
asserts identical observable output: same success or revert, same issued id, same `getOrder`
tuple, same escrow balances. Revert encodings differ by design (SPEC.md 8 rule 3 puts
NaiveEscrow on strings, 3.2 puts CascEscrow on custom errors), so the assertion is on the
reverting condition, not the revert data, the same line the frozen suite's hooks draw.

Token instances are shared between the two escrows per run. The observed-delta rule reads the
escrow's own balance by address, so the two record independent deltas from one token contract
and the token addresses in the two tuples are comparable.

Result:

```
[PASS] testFuzz_Diff_CreateCancel  (runs: 10000)
[PASS] testFuzz_Diff_CreateFill    (runs: 10000)
[PASS] test_Diff_FullFeeZeroDelta_BothRevert
[PASS] test_Diff_Uint128Exact_BothStoreMax
[PASS] test_Diff_Uint128Overflow_BothRevertIdentically
5 passed; 0 failed
```

The two fuzz functions cover standard, fee-on-transfer and inflating tokens across 10,000 runs
each. The three explicit tests pin the `uint128` boundary from both sides and the full-fee
zero-delta case. No divergence was found. This is the test that would have caught A12: the two
implementations agree on the same input, including the boundary where they once did not.

## Mutation

Eleven mutants, each a single change to one predicate or effect, run against two arms: the
spec suite (transition and edge tests, E17 excluded for run time) and the differential test. A
mutant is **killed** if at least one test fails, **survived** if every test still passes. A
survivor is a real gap in the suite. The baseline with no mutation passes both arms, which
proves the harness fails for real reasons and not spuriously.

| Mutant | spec | differential |
| --- | --- | --- |
| casc: overflow check off (`delta > uint128.max`) | KILLED | KILLED |
| casc: zero-amount check off | KILLED | KILLED |
| casc: zero observed-delta check off | KILLED | KILLED |
| casc: zero-address check off | KILLED | survived |
| casc: status check flipped (`!=` to `==`) | KILLED | KILLED |
| casc: maker check off | KILLED | survived |
| casc: fill status write removed | KILLED | KILLED |
| naive: overflow check off | KILLED | KILLED |
| naive: zero-amount check off | KILLED | KILLED |
| naive: maker check off | KILLED | survived |
| naive: fill status write removed | KILLED | KILLED |

**Every mutant is killed by at least one arm. None survives the suite.** The spec suite kills
all eleven. The differential kills eight. The three it does not, the zero-address and the two
maker-check mutants, are outside its scope by construction: it drives valid non-zero token
addresses and cancels as the maker, and the spec suite owns those input classes through E18,
E13 and the transition tests. The division is stated so a `survived` in the differential column
is not read as a hole. There is no hole; there is a scope boundary.

The `overflow check off` mutant is the A12 bug reintroduced. Both arms kill it, on both
implementations. That is the anecdote turned into a repeatable result.

## What this still does not prove

Mutation testing is bounded by the mutants written. Eleven predicates were mutated; the operator
set is not exhaustive, and no tool enumerated every mutation point. A surviving mutant class that
was never generated would not appear here. This is a floor under the suite, higher than coverage
alone, not a ceiling.

## Reproduce

```
forge test --match-path test/EscrowDifferential.t.sol
```

Mutation was run by a script outside the repo that applies each change with `perl`, runs the two
arms, and reverts with `git checkout`. It is not committed, because a committed mutation harness
that mutates `src/` risks leaving the frozen artifacts changed. The mutants are listed above
exactly enough to re-derive by hand.
