# Escrow variants: what they are and how to choose

The escrow is a family. Each variant matches a real settlement need and a distinct trust model,
rather than one contract with every option bolted on. This guide explains what each variant is, why
it exists, when to choose it, and which needs are deliberately out of scope.

The four built variants are tested in this repository. Claims about adjacent patterns and external
facts are summarized from public sources listed at the end.

What is on this page:

1. The one question that picks a variant
2. The four built variants
3. The trust models, explained
4. Adjacent archetypes not built, and why
5. Choosing: a decision table
6. Why a family, not one contract

## 1. The one question that picks a variant

Every escrow holds funds and releases them when some authority says so. The whole family is
organized by one question: who or what do you trust to authorize release.

```mermaid
flowchart TD
    Q{"Who or what authorizes release?"}
    Q -->|"nobody, the code alone"| E["escrow"]
    Q -->|"a clock"| D["deposit-escrow"]
    Q -->|"a neutral party"| A["arbitrated-escrow"]
    Q -->|"an external fact"| C["conditional-escrow"]
```

- **Nobody, the code alone.** Two parties swap two on-chain tokens, all or nothing. No third party
  is needed because the swap is atomic.
- **A clock.** Release turns on a deadline: a review window that favors one party, or a timelock.
- **A neutral party.** A human or a court resolves a disagreement and rules who gets the funds.
- **An external fact.** Release turns on a price, an event, or a proof that a contract cannot know by
  itself, so it reads an oracle.

Those four answers are the four variants.

## 2. The four built variants

| Variant | Archetype | Trusts | Use it when |
| --- | --- | --- | --- |
| `escrow/` | Two-party atomic swap | The code alone | Two known on-chain tokens are swapped at an agreed ratio, no conditions |
| `deposit-escrow/` | Deposit-release, confirm-or-timeout | A review window | One party pays for an off-chain deliverable, no neutral arbiter, the window is the protection |
| `arbitrated-escrow/` | Milestone escrow with dispute resolution | A neutral arbitrator | Disagreement is a real risk, staged delivery, an ERC-792 arbitrator settles disputes |
| `conditional-escrow/` | Oracle-gated swap | An external condition | Release should turn on a price or an event, read through the `ICondition` seam |

**escrow (base).** The most fundamental escrow: a maker escrows tokenA and names the tokenB a taker
must pay, and a fill settles both legs in one transaction or reverts. There is no third party and no
condition. This is the trustless OTC swap, the shape the token-swap literature calls an atomic swap.

**deposit-escrow.** The everyday meaning of the word: a payer funds a payee against a review
deadline, then confirms (release) or rejects (refund) within the window, and after the window anyone
may claim the funds for the payee. It has no arbiter, so it cannot judge an off-chain deliverable;
the deadline resolves ambiguity in the payee's favor. This is the freelance and marketplace pattern.

**arbitrated-escrow.** When a deal can go wrong and someone has to decide, this variant adds a
neutral third party. A payer deposits a total split into ordered milestones and releases them as
work is delivered; either party can escalate the unreleased remainder to an ERC-792 arbitrator (a
Kleros court, a multisig, or a UMA-backed adapter), and review and dispute deadlines guarantee no
path locks funds forever. An optional compliance gate restricts who may take part. This is the
institutional pattern.

**conditional-escrow.** When release should depend on an external fact rather than a party's action,
this variant gates the fill on a condition read through one interface, `ICondition`. The condition
is the oracle attachment point: a price threshold, a proof of reserve, or a resolved event. It
generalizes OpenZeppelin's abstract `ConditionalEscrow`, which likewise only releases when a
condition returns true, into a pluggable external predicate so any oracle is an adapter.

## 3. The trust models, explained

The variants differ in exactly one thing, where trust sits, and understanding that is the whole
decision.

- **Trustless (base).** The atomic swap needs no third party because it cannot half-settle: both
  transfers happen in one transaction or none do. The counterparty risk is removed by atomicity,
  which is the same property that makes cross-chain HTLC swaps trustless.
- **The clock (deposit).** With no neutral party, a deadline is the tie-breaker. The payer's
  protection is the window in which they may reject; the payee's protection is that the window
  closes in their favor. The trust is that the payer acts honestly within the window, with the
  timeout as the backstop.
- **The neutral party (arbitrated).** When neither the code nor a clock can decide who is right, a
  human or a court does. Blockchain dispute resolution takes several forms: crowdsourced jurors
  (Kleros), a two-of-three multisig with an agreed mediator (the OpenBazaar model), or a token-holder
  vote. The escrow integrates the ERC-792 standard so any of these plugs in.
- **The oracle (conditional).** When release turns on a verifiable external fact, a contract reads an
  oracle rather than trusting a party. The trust moves to the data source and its guards. See
  `../oracles/customization` for the full oracle menu.

## 4. Adjacent archetypes not built, and why

An honest family names what it leaves out. These are real escrow patterns that are out of scope, and
what you would reach for instead.

- **Cross-chain atomic swap (HTLC).** A hashed timelock contract swaps assets across two chains with
  a shared hashlock and staggered timelocks. It solves cross-chain settlement, which none of these
  same-chain variants address. Reach for an HTLC or a bridge protocol when the two assets live on
  different chains.
- **Timelock and vesting.** Release funds after a block height or date, or unlock them on a schedule.
  This is a time-distribution problem, not a two-party settlement, and is served by dedicated vesting
  and timelock contracts.
- **Payment streaming.** Continuous per-second release, as Sablier and Superfluid do, for salaries
  and grants. It is a flow, not a hold-and-release, so it is a different contract shape entirely.

- **Multi-signature escrow.** An M-of-N release where several named signers must agree. Where the
  arbitrated variant centralizes the neutral decision in one ERC-792 arbitrator, a multisig spreads
  it across signers. A multisig can back the arbitrated variant's arbitrator rather than replacing
  the family.
- **Crowdfund refund escrow.** OpenZeppelin's `RefundEscrow` holds deposits from many funders for
  one beneficiary, releasing to the beneficiary on success or refunding all depositors on failure.
  That is a one-to-many crowdfunding shape, not the two-party settlement these variants target.

A note on fit: on-chain escrow works best where the release condition is clearly definable and
verifiable. Consumer physical-goods disputes (was the item as described, was it delivered) need
off-chain judgment, which is why those settle through the arbitrated variant's neutral party rather
than through code alone.

## 5. Choosing: a decision table

| Your situation | Variant |
| --- | --- |
| Swap two on-chain tokens directly, no conditions | `escrow/` |
| Pay for an off-chain deliverable, trust a review window, no arbiter | `deposit-escrow/` |
| Staged delivery, disputes are likely, need a neutral decision | `arbitrated-escrow/` |
| Release should turn on a price or an external event | `conditional-escrow/` |
| The two assets are on different chains | An HTLC or bridge, not this family |
| Release on a schedule or after a date | A vesting or timelock contract |
| Pay a continuous stream over time | A streaming protocol |
| Many funders, refund all or pay one beneficiary | A crowdfund refund escrow |

## 6. Why a family, not one contract

One contract that did all of this would carry every branch on every path, and every branch is a
place to be wrong. Instead each variant is small and single-purpose, and they share one proven
safety core rather than re-inventing it: the observed-delta deposit rule that makes fee-on-transfer
tokens safe, Checks-Effects-Interactions ordering against reentrancy, the OpenZeppelin-matching
SafeERC20 wrapper, and per-order accounting so one order can never touch another's funds. That core
is specified once in `escrow/SPEC.md` and reused verbatim, which is why each variant reaches 100%
coverage with mutation and formal proofs on a surface small enough to actually verify.

## Sources

- Token swap and escrow patterns (CSIRO blockchain patterns):
  https://research.csiro.au/blockchainpatterns/general-patterns/blockchain-payment-patterns/token-swap/
- OpenZeppelin escrow library (Escrow, ConditionalEscrow, RefundEscrow):
  https://docs.openzeppelin.com/contracts/4.x/api/utils
- Kleros escrow and crowdsourced dispute resolution: https://kleros.io/escrow/
- Hashed timelock contracts and cross-chain atomic swaps:
  https://scryptplatform.medium.com/cross-chain-atomic-swaps-f13e874fcaa7
- Sablier and streaming payments overview: https://www.nadcab.com/blog/streaming-payments-in-smart-contract
- Patterns for blockchain-based payment applications (survey): https://arxiv.org/pdf/2102.09810
