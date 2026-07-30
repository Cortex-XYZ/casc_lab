# Escrow tests

81 tests. All pass. A shared, implementation-agnostic suite of 76 tests (38 per implementation)
plus 5 differential tests running both implementations on identical input.

## The shared suite

`EscrowSpec.t.sol`, `EscrowInvariants.t.sol`, and `EscrowReentryCreate.t.sol` are abstract.
They name no implementation and no revert encoding, and take an address through a
`deployEscrow` seam. `CascEscrow` and `NaiveEscrow` each supply a thin harness
(`CascEscrow.t.sol`, `NaiveEscrow.t.sol`) and run all three unmodified. That is the only thing
showing the two implement one specification rather than two.

The 38 tests per implementation break down as:

- **13 transition-table tests**, one per cell of the SPEC section 2.1 table, with the
  `(Open, cancel)` cell split by caller.
- **20 named edge cases**, E1 through E20 in SPEC section 10. That table is the test plan.
- **5 invariants**, INV-1 through INV-5 (SPEC section 6), each held across a fuzzing campaign.

## Differential and mutation testing

`EscrowDifferential.t.sol` runs both implementations on identical input and asserts they return
identical results, which coverage alone cannot show. Mutation testing (eleven mutants, all
killed) is the other strengthening evidence. Both are described in `SUITE_STRENGTH.md`, which is
worth reading: 100% coverage is a floor under a suite, not proof it discriminates, and that
file shows the difference with two recorded cases where the suite passed while something was
wrong.

## Formal verification

`halmos/` proves seven of these properties symbolically, for every input in range rather than a
fuzzed sample, across both implementations (14 proofs). It covers value conservation on create,
fill and cancel, the maker-only cancel rule, both absorbing states, and the zero-amount
rejection. Fee-on-transfer, the overflow boundary, and reentrancy stay with the forge suite,
which owns those input classes. The harness is checked for vacuity the same way the fuzzing
harness is baselined in `SUITE_STRENGTH.md`. See `halmos/README.md`.

## Mocks and handlers

`mocks/` holds adversarial ERC20s: a fee-on-transfer token, a token returning nothing, a token
returning `false`, a reverting token, and a re-entering token. `handlers/` holds the invariant
fuzzing handler. These are test tools, not the artifact, and their coverage is reported
separately from the two contracts (`../performance/`).

## Running

From the `escrow/` directory:

```
forge test                                              # all 81
forge test --match-contract EscrowSpec                  # the transition and edge-case suite
forge test --match-test invariant                       # the five invariants
forge coverage --no-match-test "test_E17" --report summary
```

CI runs `forge build` and `forge test` on every push that touches this folder. The workflow is
at the repository root, `.github/workflows/evm-solidity-escrow-ci.yml`, path-scoped to this
escrow so it never runs on another framework folder.
