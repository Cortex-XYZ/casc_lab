# Arbitrated escrow specification

The contract this folder is built against. `ArbitratedEscrow` implements this document exactly.
When code and this specification disagree, the specification is the reference. This is iteration 2,
the institutional variant. It reuses the base escrow's safety rules (`../escrow/SPEC.md` sections
5, 7, 8) and specifies the new state machine, the ERC-792 arbitration surface, and the ERC-3643
compliance gate.

## 1. Artifact

A milestone escrow with neutral dispute resolution.

- A payer deposits a total, split into ordered milestones, for a named payee.
- The payer releases milestones one by one as work is delivered.
- Either party may open a dispute over the unreleased remainder, resolved by an ERC-792
  arbitrator chosen at open time.
- A review deadline lets the payee claim the remainder if the payer goes silent; a dispute
  deadline refunds the payer if the arbitrator goes silent. No path locks funds forever.
- An optional ERC-3643-style compliance gate restricts who may take part.

There is no contract admin. The arbitrator is per-agreement and its only power is to rule a
disputed remainder to one party or the other; it cannot move funds otherwise, cannot pause, and
cannot touch a released milestone.

**Grounding.** The arbitration surface is ERC-792 (`IArbitrator` / `IArbitrable`), so any ERC-792
arbitrator works: a Kleros court, a multisig adapter, or a UMA-optimistic-oracle adapter. The
compliance surface is ERC-3643-shaped (`canTransfer`). The contract integrates the standards; it
embeds no provider and no KYC logic. See the design record for why each was chosen.

## 2. State machine

Four states. `None` is an id never issued. `Resolved` is absorbing and means no funds are held.
`Active` covers a partially released agreement (funds still held, milestones may remain).

```
        open()                      releaseNext() x N (payer)
  None ────────► Active ──────────────────────────────────► Resolved
                  │  │                                          ▲
                  │  └── claimRemainder() (anyone, t >= deadline) ┘  → payee
                  │
                  │ dispute() (payer or payee)
                  ▼
              Disputed ── rule(_, ruling) (arbitrator) ─────► Resolved  → payee | payer
                  │
                  └── timeoutDispute() (anyone, t >= disputeDeadline) ► Resolved → payer
```

### 2.1 Transition table

`t` is `block.timestamp`, `d` the review deadline, `dd` the dispute deadline.

| State \ Call | `open` | `releaseNext` | `claimRemainder` | `dispute` | `rule` | `timeoutDispute` |
| --- | --- | --- | --- | --- | --- | --- |
| **None** | new id → `Active` | `NotFunded` | `NotFunded` | `NotFunded` | `NotDisputed` | `NotDisputed` |
| **Active** | new id | payer: release next milestone; last → `Resolved`. else `NotPayer` | `t>=d`: remainder → payee, `Resolved`. else `BeforeDeadline` | payer/payee: → `Disputed`. else `NotParty` | `NotDisputed` | `NotDisputed` |
| **Disputed** | new id | `NotActive` | `NotActive` | `NotActive` | arbitrator: distribute remainder, `Resolved`. else `NotArbitrator` | `t>=dd`: remainder → payer, `Resolved`. else `BeforeDeadline` |
| **Resolved** | new id | `NotActive` | `NotActive` | `NotActive` | `NotDisputed` | `NotDisputed` |

`open` always mints a fresh id, so its column is uniform. Status is checked before caller and
before deadline everywhere, the same information-leak discipline as the base escrow.

## 3. Interface

```solidity
struct OpenParams {
    address payee; address token; address arbitrator; address compliance;
    uint128[] milestones; uint64 deadline;
}
function open(OpenParams calldata p) external returns (uint256 id);
function releaseNext(uint256 id) external;         // payer, staged release
function claimRemainder(uint256 id) external;      // anyone, after deadline, pays payee
function dispute(uint256 id) external payable;     // payer or payee, forwards fee to arbitrator
function rule(uint256 disputeID, uint256 ruling) external;  // ERC-792 callback, arbitrator only
function timeoutDispute(uint256 id) external;      // anyone, after dispute deadline, refunds payer
function getAgreement(uint256 id) external view returns (Agreement memory);
function milestoneCount(uint256 id) external view returns (uint256);
```

### 3.1 Ruling convention (ERC-792)

`rule` accepts a two-choice ruling. `1` pays the remainder to the payee, `2` refunds the payer,
`0` (refuse to arbitrate) refunds the payer as the conservative default. A ruling above `2`
reverts `InvalidRuling`.

### 3.2 Events

`AgreementOpened`, `MilestoneReleased`, `AgreementResolved`, `DisputeRaised`, and the ERC-792
`Ruling(arbitrator, disputeID, ruling)`. Every state change emits at least one.

### 3.3 Errors

`NotFunded`, `NotActive`, `NotDisputed`, `NotPayer`, `NotParty`, `NotArbitrator`, `NoMilestones`,
`ZeroAmount`, `ZeroAddress`, `DeadlineNotInFuture`, `BeforeDeadline`, `NotCompliant`,
`InvalidRuling`, `AmountOverflow`, `TransferFailed`.

## 4. Data and money flow

An agreement records payer, payee, token, arbitrator, compliance, the observed `total`, the
running `released`, the review and dispute deadlines, the dispute id, the released milestone
count, and the milestone amounts. The **remainder** is always `total - released`, and every
terminal path (`claimRemainder`, `rule`, `timeoutDispute`) distributes exactly the remainder and
sets `released == total`. Storage packing is not optimized; this variant has no gas-comparison
deliverable, so clarity is preferred.

### 4.1 Observed-delta and milestone scaling

`open` records the balance actually received (SPEC.md 5.2), not the requested sum. If a
fee-on-transfer token takes a cut, the milestone amounts are scaled down proportionally so their
sum equals the observed total, with any rounding dust folded into the last milestone. No path
distributes more than was received.

## 5. Token handling

Inherited verbatim from the base escrow (`../escrow/SPEC.md` 5): the supported token class, the
observed-delta rule, and the OpenZeppelin v5.0.0 SafeERC20-matching bubbling wrapper.

## 6. Invariants

- **INV-1.** For every token, `balanceOf(escrow) >= sum of (total - released)` over agreements
  that are `Active` or `Disputed`.
- **INV-2.** `released <= total` always, and a `Resolved` agreement has `released == total`.
- **INV-3.** `Resolved` is absorbing.
- **INV-4.** Ids are strictly monotonic and never reused.
- **INV-5 (liveness).** No path locks funds. An `Active` agreement past its review deadline is
  always claimable for the payee; a `Disputed` agreement past its dispute deadline is always
  reclaimable for the payer. Both are proven symbolically (`tests/halmos`).

## 7. Security

- **CEI.** Every fund-moving function writes status and `released` before the token transfer, so
  a re-entering token or arbitrator hits a status check. `releaseNext` is additionally payer-only
  and `rule` arbitrator-only, so a re-entry from the token fails the caller check.
- **Timestamp dependence.** Both deadlines compare against `block.timestamp`. The windows are days
  (the dispute timeout is 30 days), far larger than any validator nudge, so a bounded nudge cannot
  flip a decision. Disclosed, not claimed away.
- **Arbitrator trust.** The arbitrator can rule the remainder to either party, and that is its
  only power. A malicious or dead arbitrator cannot steal a released milestone and cannot lock the
  remainder past the dispute deadline, because `timeoutDispute` returns it to the payer. The
  arbitrator is chosen by the payer at open time and shown to the payee before they take part.
- **External calls.** `dispute` calls the arbitrator's `createDispute` after setting `Disputed`,
  so a re-entering arbitrator finds the agreement already disputed.

## 8. Toolchain

Pinned to the base escrow: Foundry `v1.7.1`, forge-std at `bf647bd`, solc `0.8.36`, evm_version
`cancun`, optimizer at 200 runs.
