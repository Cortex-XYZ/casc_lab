# Arbitrated escrow (institutional variant)

A milestone escrow with neutral dispute resolution. A payer deposits a total split into ordered
milestones for a payee, releases them as work is delivered, and either party can escalate a
disagreement over the unreleased remainder to an ERC-792 arbitrator. Review and dispute deadlines
guarantee no path locks funds. An optional ERC-3643-style compliance gate restricts participation.

This is the institutional member of the escrow family: the two-party swap is in `../escrow/`, the
simple one-sided deposit-release escrow in `../deposit-escrow/`.

## State machine

```mermaid
stateDiagram-v2
    [*] --> Active: open() payer deposits milestones
    Active --> Active: releaseNext() per milestone
    Active --> Resolved: releaseNext() last milestone
    Active --> Resolved: claimRemainder() past review deadline
    Active --> Disputed: dispute() by either party
    Disputed --> Resolved: rule() by arbitrator
    Disputed --> Resolved: timeoutDispute() past dispute deadline
    Resolved --> [*]
```

## Contents

- `contract/ArbitratedEscrow.sol`: the contract. It is an ERC-792 `IArbitrable`.
- `SPEC.md`: the specification. Code is built against it.
- `tests/`: the Foundry suite (transition table, dispute and timeout paths, compliance gate, edge
  cases, reentrancy, invariants), with mock arbitrator and compliance contracts.
- `tests/halmos/`: Halmos symbolic proofs of conservation, dispute money-flow, access control, and
  liveness.

## Design, grounded in standards

- **Milestones.** Staged release: the payer pays each milestone as it is delivered, so a partial
  delivery is not all-or-nothing.
- **Arbitration (ERC-792).** On a dispute the contract calls the arbitrator's `createDispute`, and
  the arbitrator calls back `rule(disputeID, ruling)`. Ruling 1 pays the payee, 2 refunds the
  payer, 0 (refuse) refunds the payer. The arbitrator address is set at open time, so a Kleros
  court, a multisig, or a UMA-backed adapter all work without changing the contract.
- **Timeouts.** A review deadline lets the payee claim the remainder if the payer goes silent; a
  dispute deadline (30 days) lets anyone refund the payer if the arbitrator goes silent. This is
  the no-permanent-lock guarantee, and it holds even against a dead arbitrator.
- **Compliance (ERC-3643 shape).** An optional `canTransfer(payer, payee, total)` gate at open,
  address zero for permissionless. A regulated deployment points it at an identity registry.

## Safety

Token handling, Checks-Effects-Interactions ordering, the observed-delta rule, and the
OpenZeppelin-matching SafeERC20 wrapper are inherited verbatim from the base escrow
(`../escrow/SPEC.md` sections 5, 7, 8). The arbitrator's only power is to rule a disputed
remainder to one party; it cannot seize a released milestone, pause, or lock funds past the
dispute deadline. See `SPEC.md` section 7.

## Testing

```
forge test
forge coverage --report summary
```

The contract is at 100% line, statement, branch, and function coverage. The invariants (SPEC
section 6) run as stateful fuzzing across all actions, and the conservation, dispute money-flow,
access-control, and liveness properties are proven symbolically with Halmos (`tests/halmos/`). CI
builds, tests, and formally verifies this folder through the repository-root workflow.

## Status

Reference implementation, iteration 2. Not deployed or third-party audited. Assessed against the
base escrow's standards (spec, tests, coverage, formal proofs), not a substitute for an
independent audit before real funds.
