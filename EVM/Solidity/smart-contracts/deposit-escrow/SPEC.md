# Deposit escrow specification

The contract this folder is built against. `DepositEscrow` implements this document exactly. When
code and this specification disagree, the specification is the reference. This is iteration 2, the
simple variant. It reuses the base escrow's safety rules (`../escrow/SPEC.md` sections 5, 7, 8)
and changes only the state machine, so this document specifies the new machine and points to the
base for the parts held in common.

## 1. Artifact

A one-sided ERC20 deposit-release escrow, the confirm-or-timeout pattern.

- A payer deposits `amount` of a token for a named payee, against a review deadline.
- Within the window the payer may `release` the funds to the payee, or `refund` them to
  themselves.
- Once the deadline passes with no refund, anyone may `claim` the funds for the payee.

No oracle, no arbiter, no fees, no admin, no upgradeability, no pausing. There is no privileged
address: the payer and payee are per-agreement, not contract roles.

**Trust model, stated plainly.** Without a neutral third party the contract cannot judge whether
the off-chain deliverable was met, so the deadline resolves the ambiguity: it favors the payee. If
the payer does not refund before the deadline, the payee is entitled to the funds. The payer's
protection is the review window in which they may reject. Neutral dispute resolution is the job of
the institutional variant (`../arbitrated-escrow/`), not this contract. Choosing this contract is
choosing to trust the payer to act within the window, with the timeout as the payee's backstop.

## 2. State machine

Four states. `None` is the state of an id never issued. `Released` and `Refunded` are absorbing.
`Released` is reached two ways: the payer's `release`, or anyone's `claim` after the deadline.
Both mean the payee has been paid.

```
                 open()
      None ───────────────────► Funded
                                  │
       release() (payer, any time)│  claim() (anyone, at/after deadline)
      Released ◄──────────────────┤
                                  │  refund() (payer, before deadline)
      Refunded ◄──────────────────┘
```

### 2.1 Transition table

Every cell is defined and has a named test. `t` is `block.timestamp`, `d` the deadline.

| State \ Call | `open` | `release(id)` | `refund(id)` | `claim(id)` |
| --- | --- | --- | --- | --- |
| **None** | issues a new id, → `Funded` | revert `NotFunded` | revert `NotFunded` | revert `NotFunded` |
| **Funded** | new id | payer: → `Released`. else `NotPayer` | payer and `t < d`: → `Refunded`. non-payer: `NotPayer`. `t >= d`: `AfterDeadline` | `t >= d`: → `Released`. `t < d`: `BeforeDeadline` |
| **Released** | new id | revert `NotFunded` | revert `NotFunded` | revert `NotFunded` |
| **Refunded** | new id | revert `NotFunded` | revert `NotFunded` | revert `NotFunded` |

`open` never touches an existing agreement; it always mints a fresh id, so its column is uniform.
`refund` and `claim` check status before the deadline and before the caller, so a caller learns
`NotFunded` (the id is settled) before learning anything about the deadline or their role, the
same information-leak discipline as the base escrow's `cancel`.

## 3. Interface

```solidity
function open(address payee, address token, uint128 amount, uint64 deadline)
    external returns (uint256 id);
function release(uint256 id) external;
function refund(uint256 id) external;
function claim(uint256 id) external;
function getAgreement(uint256 id) external view returns (Agreement memory);
```

### 3.1 Events

One event per transition.

```solidity
event AgreementOpened(
    uint256 indexed id, address indexed payer, address indexed payee,
    address token, uint128 amount, uint64 deadline
);
event AgreementReleased(uint256 indexed id, address indexed payee); // payer release
event AgreementRefunded(uint256 indexed id, address indexed payer);
event AgreementClaimed(uint256 indexed id, address indexed payee);  // post-deadline claim
```

`AgreementReleased` and `AgreementClaimed` both move an agreement to `Released`; they are distinct
so the trigger (early payer release vs deadline claim) is visible on-chain. `AgreementOpened.amount`
is the observed amount, not the requested one (section 5).

### 3.2 Errors

```solidity
error NotFunded(uint256 id);
error NotPayer(uint256 id, address caller);
error ZeroAmount();
error ZeroAddress();
error DeadlineNotInFuture();
error BeforeDeadline(uint256 id);
error AfterDeadline(uint256 id);
error TransferFailed(address token);
error AmountOverflow();
```

## 4. Data

### 4.1 Agreement

```solidity
struct Agreement {
    address payer;
    Status status;   // None, Funded, Released, Refunded
    address payee;
    address token;
    uint128 amount;
    uint64 deadline;
}
```

Four storage slots: `payer`+`status` in slot 0, `payee` in 1, `token` in 2, `amount`+`deadline`
in 3. `uint128` for amount matches the base and admits every realistic supply; `uint64` for the
deadline is unix seconds.

### 4.2 Ids

Monotonic. The first issued id is 1; id 0 is the `None` sentinel and is never issued. Stored in a
mapping, never an array, so cost does not depend on how many agreements exist.

## 5. Token handling

Inherited verbatim from the base escrow, `../escrow/SPEC.md`:

- **5.1 Supported token class and the bubbling SafeERC20 wrapper.** Standard, returns-nothing,
  and fee-on-transfer ERC20s. The wrapper matches OpenZeppelin v5.0.0 `SafeERC20`.
- **5.2 Observed-delta rule.** `open` records the balance actually received, not the requested
  amount, and reverts `AmountOverflow` if that delta exceeds `uint128` or `ZeroAmount` if it is
  zero. This is the fee-on-transfer correctness rule, and it is the reason `amount` in storage and
  in the event is the observed amount.

## 6. Invariants

- **INV-1.** For every token T, `balanceOf(escrow) >= sum of amount over Funded agreements with
  token == T`. An inequality: anyone can donate to the escrow.
- **INV-2.** `Released` and `Refunded` are absorbing.
- **INV-3.** No `Funded` agreement has `amount == 0`.
- **INV-4.** Ids are strictly monotonic and never reused.
- **INV-5.** Every state change emits exactly one event.
- **INV-6 (liveness).** A `Funded` agreement with `block.timestamp >= deadline` is always
  claimable: `claim` cannot revert on it. This is the no-permanent-lock guarantee and is proven
  symbolically (`tests/halmos`, `check_claim_never_reverts_after_deadline`).

## 7. Security

- **CEI.** `release`, `refund`, and `claim` write status before the token movement, so a
  re-entering token hits the `NotFunded` check on the same id. Tested (`test_reentrancy_*`).
- **Timestamp dependence.** The deadline compares against `block.timestamp`, which a validator can
  nudge by a few seconds. The review windows are on the order of hours to days, so a bounded
  validator nudge cannot flip a decision that was not already at its boundary. This is disclosed,
  not claimed away; a deployment that needs second-level precision should not use a wall-clock
  deadline.
- **No permanent lock.** INV-6. After the deadline `claim` is permissionless and always pays the
  payee, so no agreement can be stranded by an inactive payer.

## 8. Toolchain

Pinned to the base escrow: Foundry `v1.7.1`, forge-std at `bf647bd`, solc `0.8.36`, evm_version
`cancun`, optimizer at 200 runs.
