# Yul ETH Escrow Specification

## Status

This document defines the behavior required for the first EVM escrow implemented in
Yul. It is the reviewable source of truth for the contract, tests, and benchmarks.

The first version intentionally supports one agreement and native ETH. Features such
as ERC-20 tokens, fees, partial settlement, upgradeability, and oracle conditions are
out of scope.

## Goals

- Hold an exact amount of ETH until the agreement is released or refunded.
- Give the buyer and seller a way to dispute a funded agreement.
- Give a designated arbiter authority to resolve a dispute.
- Keep the state machine small enough to audit and reproduce in other languages.
- Expose a conventional EVM ABI so standard clients can call the Yul contract.
- Establish behavior that can be tested against a readable reference implementation.

## Participants and terms

Each deployed contract represents one escrow agreement with immutable terms:

| Term | Meaning |
| --- | --- |
| `buyer` | Creates the agreement, funds it, and may release or reclaim the funds. |
| `seller` | Receives the funds after a successful release. |
| `arbiter` | Chooses the recipient after a dispute. |
| `amount` | The exact amount of ETH required to fund the agreement. |
| `deadline` | The earliest timestamp at which an undisputed escrow may be refunded. |

The deployment must reject terms where:

- `buyer`, `seller`, or `arbiter` is the zero address;
- any two participant addresses are equal;
- `amount` is zero; or
- `deadline` is not later than the deployment block timestamp.

The buyer is the account that deploys the contract. The seller, arbiter, amount, and
deadline are supplied as constructor arguments.

## Ordinary settlement milestone

The current implementation establishes immutable agreement terms, accepts exact
buyer funding, and supports both undisputed settlement paths. The buyer may release a
funded escrow to the seller at any time or reclaim it at or after the deadline. Dispute
transitions remain intentionally unimplemented.

### Constructor encoding

The Yul object has no Solidity-generated constructor wrapper. A deployment client must
append exactly four ABI-encoded 32-byte words to the compiled creation bytecode:

| Byte range | Value | ABI type |
| --- | --- | --- |
| `0x00..0x1f` | seller | `address` |
| `0x20..0x3f` | arbiter | `address` |
| `0x40..0x5f` | amount | `uint256` |
| `0x60..0x7f` | deadline | `uint256` |

For example, a Solidity deployment helper can construct the complete init code as:

```solidity
bytes memory initCode = bytes.concat(
    compiledYulCreationCode,
    abi.encode(seller, arbiter, amount, deadline)
);
```

The creation code uses its caller as the buyer. It rejects deployment value, missing or
trailing constructor bytes, noncanonical address words, zero participant addresses,
duplicate participants, a zero amount, and a deadline that is not strictly later than
the deployment timestamp.

Validation occurs in that order so a malformed deployment always reports the same
error. After validation, the constructor copies the runtime code into memory and uses
Yul's `setimmutable` instruction to patch buyer, seller, arbiter, amount, and deadline
into that copy. Runtime reads use `loadimmutable`; the terms do not occupy EVM storage.

### Current ABI

| Signature | Selector | Behavior or return encoding |
| --- | --- | --- |
| `fund()` | `0xb60d4288` | Buyer deposits exactly `amount`; returns no data |
| `release()` | `0x86d1a69f` | Pays exactly `amount` to seller; returns no data |
| `refundAfterExpiry()` | `0xea44ea80` | Pays exactly `amount` to buyer; returns no data |
| `status()` | `0x200d2ed2` | One ABI word containing the current `uint8` state |
| `terms()` | `0xd5025625` | Five ABI words: buyer, seller, arbiter, amount, deadline |

All five functions require exactly four calldata bytes. Only `fund()` accepts ETH.

### Current custom errors

All current errors take no arguments, so revert data is exactly the four-byte selector.

| Error | Selector | Used when |
| --- | --- | --- |
| `UnexpectedValue()` | `0x123146a6` | Deployment or a read-only call receives ETH |
| `InvalidConstructorData()` | `0x8ff23bd4` | Constructor length or address encoding is invalid |
| `ZeroAddress()` | `0xd92e233d` | Seller or arbiter is the zero address |
| `DuplicateParticipant()` | `0xfbae8805` | Two participant roles use the same address |
| `ZeroAmount()` | `0x1f2a2005` | Amount is zero |
| `InvalidDeadline()` | `0x769d11e4` | Deadline is current or past |
| `InvalidCalldata()` | `0x8129bbcd` | Runtime calldata is not exactly four bytes |
| `UnknownSelector()` | `0xdc66f673` | A four-byte selector is not supported |
| `Unauthorized()` | `0x82b42900` | A caller lacks authority for the requested transition |
| `InvalidState()` | `0xbaf3f0f7` | The transition is unavailable from the current state |
| `IncorrectAmount()` | `0x69640e72` | Funding value does not equal the immutable amount |
| `DeadlinePassed()` | `0x70f65caa` | Funding is attempted at or after the deadline |
| `DeadlineNotReached()` | `0x66ec4ee6` | Refund is attempted before the deadline |
| `TransferFailed()` | `0x90b8ec18` | The seller or buyer rejects the settlement payment |

## States

| Value | State | Meaning |
| --- | --- | --- |
| `0` | `Created` | The agreement exists but has not been funded. |
| `1` | `Funded` | The exact agreed amount is held by the contract. |
| `2` | `Disputed` | Settlement is frozen until the arbiter resolves the dispute. |
| `3` | `Released` | The agreed amount was paid to the seller. This state is terminal. |
| `4` | `Refunded` | The agreed amount was returned to the buyer. This state is terminal. |

The runtime stores the current state in storage slot `0`. New storage is zero-initialized,
so deployment begins in `Created`. Each successful transition writes its new state
before emitting the corresponding event. Release and refund write terminal state before
the external payment; a failed payment reverts the write and discards the event.

The numeric representation of each state is part of the public ABI. Tests must prevent
accidental renumbering.

## State transitions

| Operation | Caller | Preconditions | Result |
| --- | --- | --- | --- |
| Fund | Buyer | State is `Created`; current time is before the deadline; call value equals `amount`. | State becomes `Funded`. |
| Release | Buyer | State is `Funded`; call value is zero. | State becomes `Released`; `amount` is sent to the seller. |
| Open dispute | Buyer or seller | State is `Funded`; current time is before the deadline; call value is zero. | State becomes `Disputed`. |
| Refund after expiry | Buyer | State is `Funded`; current time is at least the deadline; call value is zero. | State becomes `Refunded`; `amount` is sent to the buyer. |
| Resolve for seller | Arbiter | State is `Disputed`; call value is zero. | State becomes `Released`; `amount` is sent to the seller. |
| Resolve for buyer | Arbiter | State is `Disputed`; call value is zero. | State becomes `Refunded`; `amount` is sent to the buyer. |

No transition leaves `Released` or `Refunded`. A dispute does not expire automatically.
Arbiter availability is therefore an explicit trust and liveness assumption in version
one.

## External interface

The implementation must expose an ABI equivalent to these operations:

- `fund()` funds the escrow.
- `release()` releases a funded, undisputed escrow to the seller.
- `openDispute()` freezes ordinary settlement.
- `refundAfterExpiry()` refunds an expired, undisputed escrow to the buyer.
- `resolve(bool releaseToSeller)` resolves a dispute. `true` selects the seller and
  `false` selects the buyer.
- `status()` returns the current state.
- `terms()` returns the buyer, seller, arbiter, amount, and deadline.

The final implementation must publish the function selectors, event topics, constructor
encoding, return encoding, and error selectors used by the Yul dispatcher.

Calls must use canonical ABI encoding:

- fixed-size calls must have exactly the documented calldata length;
- a Boolean argument must be encoded as `0` or `1`;
- unused high bits in encoded addresses must be zero; and
- every operation except `fund()` must reject a nonzero call value.

Unknown selectors, empty calldata, and direct ETH transfers must revert. ETH can enter
through `fund()` only, except when another contract forcibly transfers ETH.

## Events

Successful transitions must emit enough information for an off-chain client to rebuild
the agreement history:

- `EscrowFunded(address indexed buyer, uint256 amount)`
- `DisputeOpened(address indexed openedBy)`
- `EscrowReleased(address indexed seller, uint256 amount)`
- `EscrowRefunded(address indexed buyer, uint256 amount)`

The implemented event topics are:

| Event | Topic |
| --- | --- |
| `EscrowFunded(address,uint256)` | `0x511c3b325f63024e6754176648b89f4bab878b1712366d9bf3729c501dcbad79` |
| `EscrowReleased(address,uint256)` | `0xe327b247066bdf32cf2493778e3fce4339b69c1e379a3b0dc780779bf67fe155` |
| `EscrowRefunded(address,uint256)` | `0x894ce7cc354d2a39de53f8dab6b0ad8c5ac65641e68aa2154fdb88bcc387e3dd` |

An event must be emitted only when its corresponding transition succeeds.

## Errors

Failures must use custom error selectors rather than revert strings. The implementation
must distinguish at least these categories:

- unauthorized caller;
- invalid state;
- invalid deployment terms;
- incorrect ETH amount;
- deadline already passed;
- deadline not reached;
- malformed or unknown calldata; and
- failed ETH transfer.

The implementation may use more specific errors if the additional distinction is useful
to clients and does not create inconsistent behavior between implementations.

## ETH accounting

The escrow credits exactly `amount` when `fund()` succeeds and pays exactly `amount`
during settlement. It must not use the contract's entire balance as the credited amount.

An EVM contract can force ETH into the escrow through `SELFDESTRUCT`. Forced ETH must
not:

- change the agreement state;
- allow an underfunded `fund()` call;
- increase either participant's settlement; or
- make a terminal transition executable again.

Version one does not provide a forced-ETH recovery mechanism. Any balance above the
credited amount remains locked. This avoids granting an administrative withdrawal power.

## Settlement safety

Before attempting an ETH transfer, the implementation must set the appropriate terminal
state. If the external call re-enters the escrow, the terminal state must prevent a
second settlement.

If the ETH transfer fails, the complete operation must revert. EVM revert semantics must
restore the previous state and discard the event, leaving the authorized participant
free to retry.

The implementation must not delegate execution to a participant or use `tx.origin` for
authorization.

## Required invariants

Tests must continuously check these properties:

1. The escrow can move only through a transition listed in this specification.
2. A terminal state never changes.
3. At most one successful settlement occurs.
4. The total credited amount is either held by the escrow or paid once to the selected
   recipient.
5. No caller can exercise another participant's authority.
6. The arbiter can settle only a disputed escrow.
7. Expiry cannot settle a disputed escrow.
8. Forced ETH does not change the credited amount or recipient payout.
9. Reentrancy cannot produce a second payment or event.
10. A reverted operation changes no state and emits no event.

## Required test groups

- Every valid state transition.
- Every transition attempted from an invalid state.
- Every operation called by unauthorized accounts.
- Funding with zero, insufficient, and excessive ETH.
- Calls immediately before, at, and after the deadline.
- Malformed calldata, trailing calldata, unknown selectors, and noncanonical Boolean
  values.
- Direct and forced ETH transfers.
- A seller and buyer that reject ETH.
- Reentrant seller and buyer contracts.
- Stateful fuzzing of operation sequences and participants.
- Gas snapshots for deployment and each successful transition.
- Runtime and deployment bytecode-size measurements.

## Benchmark rules

Gas comparisons must use the same compiler version, optimizer settings, EVM target,
test environment, agreement terms, and transaction sequence. Reports must include:

- compiler and tool versions;
- deployment gas;
- runtime bytecode size;
- gas for every successful transition;
- gas for representative rejected calls; and
- before-and-after measurements for each claimed optimization.

An optimization is acceptable only when the invariant and differential test suites still
pass.

## Out of scope for version one

- ERC-20 or other token standards
- Multiple agreements in one contract
- Factory or minimal-proxy deployment
- Partial funding, release, or refund
- Protocol fees
- Replaceable participants or arbiter
- Automatic or permissionless dispute resolution
- Oracle-dependent settlement
- Upgradeability
- Forced-ETH recovery

These features should be proposed separately so their security and gas effects can be
reviewed independently.
