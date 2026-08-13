# Suite strength: mutation

Measured 2026-07-28. Foundry `v1.7.1`.

100% coverage proves every branch executed, not that any assertion would have failed had a branch
behaved differently. This file is the discrimination evidence: a mutation run that injects single
bugs and checks the suite kills them. The stronger evidence is alongside it, the Halmos symbolic
proofs in `halmos/`, which prove the conservation, condition-gate, access-control, and absorbing
properties for every input rather than for the mutants written here.

There is no differential arm. Like the deposit and arbitrated variants, this variant has one
implementation, so the two-implementation comparison of the base escrow does not apply. Mutation and
formal proofs are the evidence.

The mutation covers two contracts: the escrow and the reference condition adapter. Each is mutated
against its own unit suite (invariants excluded for run time).

## Escrow: ConditionalEscrow.sol

Twelve mutants, each a single change to one predicate or effect. A mutant is **killed** if at least
one test fails, **survived** if every test still passes. The unmutated baseline passes, which proves
the harness fails for real reasons.

| Mutant | Result |
| --- | --- |
| zero-amount check off | KILLED |
| zero-address check off | KILLED |
| zero observed-delta check off | KILLED |
| overflow check off | KILLED |
| fill status check flipped (`!=` to `==`) | KILLED |
| condition gate off (`isMet` never blocks) | KILLED |
| condition gate flipped (settle only when not met) | KILLED |
| fill status write removed | KILLED |
| fill pays tokenA to maker not taker | KILLED |
| cancel status check flipped | KILLED |
| cancel maker check off | KILLED |
| cancel status write removed | KILLED |

**12 of 12 killed, no survivors.** The two condition-gate mutants are the ones that matter most:
turning the oracle gate off, and inverting it, are both caught. That is the evidence the seam is not
just present but load-bearing and tested.

## Adapter: PriceThresholdCondition.sol

Six mutants against the adapter's own unit suite.

| Mutant | Result |
| --- | --- |
| zero-feed constructor check off | KILLED |
| zero-staleness constructor check off | KILLED |
| bad-answer check off (accept zero or negative) | KILLED |
| staleness bound off | KILLED |
| future-timestamp check off | KILLED |
| direction comparison flipped | KILLED |

**6 of 6 killed, no survivors.** Every guard in the security checklist (staleness, sanity, and the
future-dated timestamp) has a test that fails when the guard is removed.

## Total

**18 of 18 killed, no survivors** across the two contracts.

## What this does not prove

Mutation is bounded by the mutants written. Eighteen predicates were mutated; the operator set is not
exhaustive. This is a floor under the suite, higher than coverage alone, and the Halmos proofs are
the stronger complement for the properties they cover.

## Reproduce

Run by `internal-qa/mutate.py`, a script kept outside the repo (a committed mutation harness that
edits `contract/` risks leaving a mutated artifact behind). It applies each change, runs the unit
suite, and reverts. The mutants are listed above exactly enough to re-derive by hand.

```
python mutate.py conditional            # the escrow
python mutate.py conditional-adapter    # the reference adapter
```
