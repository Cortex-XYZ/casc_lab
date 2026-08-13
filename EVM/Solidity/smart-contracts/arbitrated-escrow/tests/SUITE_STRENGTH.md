# Suite strength: mutation

Measured 2026-07-26. Foundry `v1.7.1`.

100% coverage proves every branch executed, not that any assertion would have failed had a branch
behaved differently. This file is the discrimination evidence: a mutation run that injects single
bugs and checks the suite kills them. The stronger evidence is alongside it, the Halmos symbolic
proofs in `halmos/`, which prove the conservation, dispute money-flow, access-control, and liveness
properties for every input.

There is no differential arm. This variant has one implementation, so the base escrow's
two-implementation comparison does not apply.

## Mutation

Fourteen mutants, each a single change to one predicate or effect, run against the unit suite
(invariants excluded for run time). A mutant is **killed** if at least one test fails. The baseline
with no mutation passes.

| Mutant | Result |
| --- | --- |
| no-milestones check off | KILLED |
| zero-milestone-amount check off | KILLED |
| deadline check off | KILLED |
| compliance gate off | KILLED |
| zero observed-delta check off | KILLED |
| overflow check off (post-transfer) | KILLED |
| release payer check off | KILLED |
| release status write removed (`Resolved` on last) | KILLED |
| claim deadline flipped | KILLED |
| dispute party check off | KILLED |
| rule arbitrator check off | KILLED |
| rule recipient flipped (payee/payer) | KILLED |
| invalid-ruling check off (`ruling > choices`) | KILLED |
| timeout deadline flipped | KILLED |

**14 of 14 killed. None survives the suite.** The mutants cover the milestone accounting, the
compliance gate, both deadlines, the ERC-792 access control (party, arbitrator), and the ruling
distribution, which are the surfaces this variant adds over the base.

## What this does not prove

Mutation is bounded by the mutants written. Fourteen predicates were mutated; the operator set is
not exhaustive. This is a floor under the suite, and the Halmos proofs are the stronger complement
for the properties they cover.

## Reproduce

Run by `internal-qa/mutate.py`, a script kept outside the repo. It applies each change, runs the
unit suite, and reverts, so `contract/` is unchanged before and after. The mutants are listed above
exactly enough to re-derive by hand.
