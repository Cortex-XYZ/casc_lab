# Conditional escrow specification

The contract this folder is built against. `ConditionalEscrow` implements this document exactly.
When code and this specification disagree, the specification is the reference. This is iteration 2,
the conditional variant. It reuses the base escrow's safety rules (`../escrow/SPEC.md` sections 5, 7,
8) and specifies the new element: a condition gate on the fill, and the `ICondition` seam that keeps
the oracle out of the escrow.

## 1. Artifact

A two-party ERC20 swap whose fill is gated on an external condition.

- A maker deposits `amountA` of tokenA, names the `amountB` of tokenB a taker must pay, and attaches
  a `condition` contract.
- A taker may `fill` only while the condition holds. Fill pays tokenB to the maker and the escrowed
  tokenA to the taker, in one transaction.
- The maker may `cancel` an open order at any time and recover tokenA. Because cancel is always
  available, a condition that never holds cannot strand funds.

No arbiter, no fees, no admin, no upgradeability, no pausing. There is no privileged address: the
maker, taker, and condition are per-order, not contract roles.

**The condition is the oracle attachment point.** The escrow depends only on one interface:

```solidity
interface ICondition {
    function isMet() external view returns (bool);
}
```

Everything oracle-specific (which provider, which feed, what threshold, what staleness) lives in the
condition contract. The escrow never learns it. A developer brings any oracle by writing a contract
that implements `ICondition`. See `../../oracles/customization` for the provider adapters, the
recipes, and the security checklist. The reference adapter `contract/PriceThresholdCondition.sol`
is the worked synchronous example.

## 2. State machine

Four states. `None` is the state of an id never issued. `Filled` and `Cancelled` are absorbing.

```
        create()                 fill() (taker, condition met)
  None ─────────► Open ──────────────────────────────────────► Filled
                   │
                   └──────────── cancel() (maker) ────────────► Cancelled
```

A fill on an order whose condition returns false reverts `ConditionNotMet` and the order stays Open,
fillable once the condition holds. A condition that reverts (for example a stale-price adapter)
bubbles its own error.

## 3. Interface

### 3.1 Events, one per transition

- `OrderCreated(id, maker, tokenA, tokenB, amountA, amountB, condition)`, where `amountA` is the
  observed amount (section 5.2 of the base spec).
- `OrderFilled(id, taker)`.
- `OrderCancelled(id)`.

### 3.2 Errors

`OrderNotOpen`, `NotMaker`, `ConditionNotMet`, `ZeroAmount`, `ZeroAddress`, `TransferFailed`,
`AmountOverflow`.

## 4. Data model

### 4.1 Order

`{ address maker; Status status; address tokenA; address tokenB; uint128 amountA; uint128 amountB;
address condition; }`. Packing is not optimized: like the arbitrated variant this carries no
gas-comparison deliverable, so clarity is chosen over slot packing.

### 4.2 Storage

Orders live in a `mapping(uint256 => Order)`, never an array, so cost does not depend on how many
orders exist. Ids are monotonic; the first issued id is 1, and id 0 is the None sentinel.

## 5. Safety rules, inherited

Inherited verbatim from the base escrow, see `../escrow/SPEC.md`:

- **5.1 Token wrapper.** The OpenZeppelin v5.0.0 SafeERC20-matching bubbling wrapper. One call per
  transfer, on every path.
- **5.2 Observed-delta deposit.** `create` records the measured balance delta, not the requested
  amount, so a fee-on-transfer token cannot make the order claim more than arrived. Checked against
  `type(uint128).max` before the narrowing cast.
- **5.3 Token class.** Standard EIP-20 tokens. Callback tokens (ERC777 and similar) and rebasing
  tokens are excluded by declaration, as in the base.

## 6. Invariants

- **INV-1.** The escrow's tokenA balance is at least the sum of tokenA in Open orders.
- **INV-3.** No Open order has a zero `amountA`.
- **INV-4.** Ids are strictly monotonic and never reused.

Each runs as a stateful fuzzing campaign in `tests/ConditionalEscrowInvariants.t.sol`, with the
handler toggling the condition so both the met and not-met fill paths run.

## 7. Ordering: Checks-Effects-Interactions

`fill` is CEI. The condition is read first, as part of Checks: `isMet()` is `view`, so the call is a
staticcall and cannot re-enter with an effect or mutate state. The status is then written to Filled
before any token transfer, so a token that re-enters `fill` on the same id hits the status check and
reverts. `cancel` is CEI on the same discipline.

The condition read is an external call to a maker-chosen contract. Because it is a staticcall, it
cannot change escrow state; its only powers are to return a boolean or to revert. A taker inspects
the condition before filling, the same way a taker inspects the tokens and amounts.

## 8. Condition contract requirements

A well-behaved condition:

- Implements `isMet()` as `view`.
- Returns false, or reverts with a clear reason, when settlement should not happen.
- For a live feed, carries the guards in the oracle security checklist: a staleness bound, decimals
  read rather than assumed, and rejection of zero, negative, or future-dated values.

The escrow does not enforce these; a condition is untrusted code the maker selects, and the taker
verifies it. The reference `PriceThresholdCondition` demonstrates the guards.

## 9. Trust model

Choosing this contract is choosing to trust the maker's chosen condition to answer honestly, and to
trust the two tokens. The escrow adds no trust beyond that: it holds tokenA, gates the swap on the
condition, and lets the maker cancel at any time. There is no admin and no way for any party to move
funds outside the swap or the cancel.

## 10. Edge cases

Rejected at `create`: a zero `amountA` or `amountB`, a zero tokenA, tokenB, or condition address, an
observed delta of zero, and an observed delta above `type(uint128).max`. Non-standard tokens behave
as in the base: a return-nothing token succeeds, a return-false token reverts `TransferFailed`, a
reverting token bubbles, and an inflating token overflows to `AmountOverflow`.

## 11. Toolchain

Pinned to the base escrow toolchain: Foundry `v1.7.1`, solc `0.8.36`, `evm_version = cancun`,
optimizer at 200 runs. See `foundry.toml`.

## 12. Out of scope

Partial fills. A deadline on the order. Multiple conditions bundled by the escrow itself, which is
instead expressed by a composing `ICondition` (an AND or OR of other conditions). Pull-oracle fee
forwarding inside `fill`, which is handled by refreshing the feed in the same transaction before the
fill. Each is a candidate for a later specification, not a gap in this one.
