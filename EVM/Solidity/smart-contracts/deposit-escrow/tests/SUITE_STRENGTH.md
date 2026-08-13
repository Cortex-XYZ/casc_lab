# Suite strength: mutation

Measured 2026-07-26. Foundry `v1.7.1`.

100% coverage proves every branch executed, not that any assertion would have failed had a branch
behaved differently. This file is the discrimination evidence: a mutation run that injects single
bugs and checks the suite kills them. The stronger evidence is alongside it, the Halmos symbolic
proofs in `halmos/`, which prove the conservation, access-control, and liveness properties for
every input rather than for the mutants written here.

There is no differential arm. Unlike the base escrow, this variant has one implementation, so the
two-implementation comparison does not apply. Mutation and formal proofs are the evidence.

## Mutation

Twelve mutants, each a single change to one predicate or effect, run against the unit suite
(invariants excluded for run time). A mutant is **killed** if at least one test fails, **survived**
if every test still passes. The baseline with no mutation passes, which proves the harness fails
for real reasons.

| Mutant | Result |
| --- | --- |
| zero-amount check off (`amount == 0`) | **survived** (equivalent, see below) |
| zero-address check off | KILLED |
| deadline check off | KILLED |
| zero observed-delta check off (`delta == 0`) | KILLED |
| overflow check off (`delta > uint128.max`) | KILLED |
| release status check flipped (`!=` to `==`) | KILLED |
| release payer check off | KILLED |
| release status write removed | KILLED |
| release recipient payee to payer | KILLED |
| refund payer check off | KILLED |
| refund deadline flipped (`>=` to `<`) | KILLED |
| claim deadline flipped (`<` to `>=`) | KILLED |

**11 of 12 killed.** The one survivor is an equivalent mutant, not a gap.

### The survivor, explained

Turning off the early `if (amount == 0) revert ZeroAmount()` does not change observable behavior on
the supported token class. With a single amount, a zero deposit still produces a zero observed
delta, and the `if (delta == 0) revert ZeroAmount()` check a few lines later reverts with the same
error. No test can distinguish the two, because both make `open(0)` revert `ZeroAmount`.

This differs from the base escrow, whose `create` takes two amounts: there the early check is the
only thing guarding `amountB == 0`, which the delta check (on `amountA`) does not see, so removing
it is caught and killed. Here the early check is redundant with the delta check and remains only as
a fail-fast guard that avoids a pointless zero-value token call and returns a clean `ZeroAmount` on
tokens that revert on zero transfers. It is kept for that reason and for shape-consistency with the
base, and the equivalence is recorded here rather than hidden.

## What this does not prove

Mutation is bounded by the mutants written. Twelve predicates were mutated; the operator set is not
exhaustive. This is a floor under the suite, higher than coverage alone, and the Halmos proofs are
the stronger complement for the properties they cover.

## Reproduce

Run by `internal-qa/mutate.py`, a script kept outside the repo (a committed mutation harness that
edits `contract/` risks leaving a mutated artifact behind). It applies each change, runs the unit
suite, and reverts. The mutants are listed above exactly enough to re-derive by hand.
