# Deposit escrow (simple variant)

A one-sided ERC20 deposit-release escrow: the confirm-or-timeout pattern. A payer deposits tokens
for a payee against a review window. Within the window the payer confirms (`release`) or rejects
(`refund`); after it, anyone may `claim` the funds for the payee. This is the everyday meaning of
"escrow" (marketplace, freelance), and the one-sided counterpart of the two-party swap in
`../escrow/`.

For the design rationale and how this sits beside the other escrow types, see `SPEC.md` and the
prior-art survey the variants were designed from.

## Contents

- `contract/DepositEscrow.sol`: the contract.
- `SPEC.md`: the specification. Code is built against it.
- `tests/`: the Foundry suite: transition table, edge cases, reentrancy, invariants.
- `tests/halmos/`: Halmos symbolic proofs of conservation, access control, and liveness.

## Model

```mermaid
stateDiagram-v2
    [*] --> Funded: open() payer deposits
    Funded --> Released: release() by payer, any time
    Funded --> Refunded: refund() by payer, before deadline
    Funded --> Released: claim() by anyone, at/after deadline
    Released --> [*]
    Refunded --> [*]
```

The deadline favors the payee: if the payer does not refund in time, the payee is entitled to the
funds and can be paid by anyone. There is no arbiter; neutral dispute resolution is the
institutional variant's job (`../arbitrated-escrow/`). The trust model is stated in full in
`SPEC.md` section 1.

## Safety

The token handling, Checks-Effects-Interactions ordering, and the OpenZeppelin-matching SafeERC20
wrapper are inherited verbatim from the base escrow (`../escrow/SPEC.md` sections 5, 7, 8),
including the observed-delta rule that makes fee-on-transfer tokens safe. Only the state machine is
new. The one added security surface is the wall-clock deadline, discussed in `SPEC.md` section 7.

## Testing

```
forge test               # transition table, edge cases, reentrancy, invariants
forge coverage --report summary
```

The contract is at 100% line, statement, branch, and function coverage. The invariants (SPEC
section 6) run as stateful fuzzing campaigns, and the conservation, access-control, and liveness
properties are additionally proven symbolically with Halmos (`tests/halmos/`). CI builds and tests
this folder through the repository-root workflow, path-scoped like the base escrow.

## Status

Reference implementation, iteration 2. Not deployed or third-party audited. Assessed against the
base escrow's standards (spec, tests, coverage, formal proofs), not a substitute for an
independent audit before real funds.
