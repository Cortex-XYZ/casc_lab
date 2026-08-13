# Escrow specification

The contract this folder is built against. Both `CascEscrow` and `NaiveEscrow` implement this
document exactly. When code and this specification disagree, the specification is the
reference.

## 1. Artifact

A two-party ERC20 swap with maker-side escrow.

- The maker deposits tokenA, naming tokenB and the amount of tokenB required.
- The taker sends tokenB to the maker and receives the escrowed tokenA.
- The maker may cancel before a fill and recover tokenA.

No oracle, no arbiter, no fees, no partial fills, no admin, no upgradeability, no pausing.
There is no privileged address in this contract. That disposes the EthTrust least-privilege
requirements as Not Applicable.

## 2. State machine

Four states. `None` is the state of an order id that has never been issued. `Filled` and
`Cancelled` are absorbing.

```
                 create()
      None ──────────────────► Open
                                │
                 fill()         │        cancel()
      Filled ◄──────────────────┴──────────────────► Cancelled
```

### 2.1 Transition table

Every cell is defined. Each has a named test.

| State \ Call | `create` | `fill(id)` | `cancel(id)` |
| --- | --- | --- | --- |
| **None** | issues a new id, → `Open` | revert `OrderNotOpen(id)` | revert `OrderNotOpen(id)` |
| **Open** | issues a new id, does not touch this order | → `Filled` | maker: → `Cancelled`. Otherwise: revert `NotMaker(id, caller)` |
| **Filled** | as above | revert `OrderNotOpen(id)` | revert `OrderNotOpen(id)` |
| **Cancelled** | as above | revert `OrderNotOpen(id)` | revert `OrderNotOpen(id)` |

`create` never operates on an existing order. It always mints a fresh id, which is why its
column is uniform.

`cancel` checks state before authorization. A non-maker calling `cancel` on a `Filled` order
gets `OrderNotOpen`, not `NotMaker`. This is deliberate: the reverse order would leak whether
an id exists to a caller who has no business knowing.

The table has 12 cells, covered by 13 named tests. The `(Open, cancel)` cell branches on
caller and needs one test per branch.

## 3. Interface

```solidity
function create(address tokenA, address tokenB, uint128 amountA, uint128 amountB)
    external returns (uint256 id);
function fill(uint256 id) external;
function cancel(uint256 id) external;
function getOrder(uint256 id) external view returns (Order memory);
```

### 3.1 Events

One event per transition, no exceptions.

```solidity
event OrderCreated(
    uint256 indexed id,
    address indexed maker,
    address indexed tokenA,
    address tokenB,
    uint128 amountA,
    uint128 amountB
);
event OrderFilled(uint256 indexed id, address indexed taker);
event OrderCancelled(uint256 indexed id);
```

`OrderCreated.amountA` is the observed amount, not the requested amount. See 5.2.

### 3.2 Errors

Custom errors, not strings. `NaiveEscrow` uses string reasons; see section 8.

```solidity
error OrderNotOpen(uint256 id);
error NotMaker(uint256 id, address caller);
error ZeroAmount();
error ZeroAddress();
error TransferFailed(address token);
error AmountOverflow();
```

## 4. Storage

### 4.1 Order layout

```
struct Order {
    address maker;      //  160 bits  ┐ slot 0
    Status  status;     //    8 bits  ┘  (88 bits free)
    address tokenA;     //  160 bits  ─  slot 1
    address tokenB;     //  160 bits  ─  slot 2
    uint128 amountA;    //  128 bits  ┐ slot 3
    uint128 amountB;    //  128 bits  ┘
}
```

Four slots, the floor for three addresses, two amounts, and a status. Three addresses are 480
bits and cannot occupy fewer than two slots; the amounts fill a third; the status rides in
slot 0's spare bits.

`uint128`, not `uint96`. A `uint96` amount would pack into three slots and remove one cold
storage read, worth 8,100 gas per read on Monad. It is rejected: `uint96` caps near 7.9e28,
which excludes real deployed tokens (SHIB alone exceeds 1e33 base units). Excluding a widely
held token to save one cold read is a bad trade. `uint128` caps near 3.4e38, which no real
ERC20 approaches.

The `Order` tuple returned by `getOrder` is normative and independent of internal packing:
`(maker, status, tokenA, tokenB, amountA, amountB)`. `Status` values are fixed: `None = 0`,
`Open = 1`, `Filled = 2`, `Cancelled = 3`. `None = 0` is forced because an unissued order
reads as zero.

### 4.2 Contract storage

```solidity
mapping(uint256 => Order) private orders;
uint256 private nextId;   // monotonic, first issued id is 1
```

Id 0 is never issued; it is the `None` sentinel. Mapping access cost does not depend on how
many keys exist, so `fill(id)` costs the same at one order and at ten thousand. Orders are held
in a mapping, never an array.

## 5. Token class

The contract's honest declaration of what it works with.

### 5.1 Supported

Standard ERC20 per EIP-20, including tokens that return nothing from `transfer` and
`transferFrom` rather than a `bool`. Tokens returning nothing are non-compliant with EIP-20 but
are deployed and widely held, so they are supported anyway.

Handling is a SafeERC20-style wrapper, matching OpenZeppelin Contracts v5.0.0
`SafeERC20._callOptionalReturn`:

- the token reverts: bubble its revert data unchanged;
- the call succeeds with non-empty returndata that decodes to `false`: revert
  `TransferFailed(token)`;
- the call succeeds with empty returndata, or decodes to `true`: success.

A bare `token.transfer(...)` anywhere in the contract is a defect. `tokenA == tokenB` is
permitted: a same-token swap at a ratio.

### 5.2 Fee-on-transfer, handled

`create` records the observed balance delta, not the requested amount:

```
before  = tokenA.balanceOf(address(this))
          tokenA.transferFrom(msg.sender, address(this), amountA)
after   = tokenA.balanceOf(address(this))
order.amountA = uint128(after - before)
```

Recording the requested amount instead is a real vulnerability, not a documentation gap. Under
a fee-on-transfer token an order records 100 while 99 arrives; on fill the contract pays out
100, and the missing unit comes from another order escrowed in the same token. The
observed-delta rule removes the class. Its cost is two `balanceOf` calls on `create` only;
`fill` and `cancel` are untouched.

The observed delta must fit in `uint128`. If `delta > type(uint128).max`, revert
`AmountOverflow()`. Both implementations check this explicitly before storing and store the
identical value. Silent truncation is forbidden: it makes the stored amount depend on storage
width rather than on the spec, and lets two implementations diverge on one input.

### 5.3 Not supported

| Class | Why, and what happens |
| --- | --- |
| **Rebasing** | Balances move after `create` with no transfer. No accounting scheme in this design can track that. Unmitigated and unmitigable here. Named in the threat model. |
| **Callback tokens (ERC777 and similar)** | Excluded by declaration. The exclusion is enforced by no mechanism and is not made safe by Checks-Effects-Interactions. A callback token can re-enter `create` from inside `create`'s own `transferFrom`, before the second `balanceOf` is read; the re-entrant deposit lands first, the outer read absorbs it, and the outer order records more than its maker deposited. Reproduced on both implementations. The attacker chooses the size of the inflation. Nothing in either contract rejects such a token, and the design deliberately does not try. See `SECURITY.md`. |

### 5.4 Rejected at `create`

- `amountA == 0` or `amountB == 0` → `ZeroAmount()`
- `tokenA == address(0)` or `tokenB == address(0)` → `ZeroAddress()`
- observed delta `== 0` → `ZeroAmount()`

## 6. Invariants

Each has a passing `forge` invariant test, holding across a fuzzing campaign.

| ID | Invariant |
| --- | --- |
| **INV-1** | For every token T: `T.balanceOf(escrow) >= Σ amountA` over all `Open` orders where `tokenA == T`. |
| **INV-2** | `Filled` and `Cancelled` are absorbing. Once set, `status` never changes again. |
| **INV-3** | No `Open` order has `amountA == 0` or `amountB == 0`. |
| **INV-4** | Every id returned by `create` strictly exceeds the previously returned id, and no id is reused. |
| **INV-5** | Every state change emits exactly one event. |

INV-1 is `>=`, not `==`. Anyone can `transfer` tokenA to the escrow with no way to refuse, so
an equality over `balanceOf` would fail on a donation rather than a bug. The observed-delta
rule keeps the internal ledger exact; the `balanceOf` inequality is slack only by donations,
and never negative.

## 7. Reentrancy: no guard, Checks-Effects-Interactions

The argument covers `fill` and `cancel` only. It does not cover `create`.

`fill(id)` executes in this order, and the order is normative:

1. Read the order.
2. Check `status == Open`, else revert.
3. Write `status = Filled`. (Effect.)
4. Emit `OrderFilled`.
5. `tokenB.transferFrom(taker, maker, amountB)`. (Interaction.)
6. `tokenA.transfer(taker, amountA)`. (Interaction.)

`cancel(id)` is identical in shape: check, write `Cancelled`, emit, then transfer. The effect
precedes every external call. Re-entering `fill(id)` on the same id hits step 2 and reverts
`OrderNotOpen`. Re-entering on a different id is an ordinary fill and harms nothing, because
accounting is per-order and per-token. A mutex would add nothing step 3 does not already do. On
Monad the guard avoided costs 683 gas transient or 11,151 in storage.

`create` is not Checks-Effects-Interactions and cannot be, because 5.2 requires the token pull
before the deposited amount is known. Under the declared token class this is harmless. Under a
callback token it is not, and 5.3 states what happens. That case is excluded by declaration and
by nothing else.

**Read-only reentrancy, disclosed.** Between steps 3 and 6, `getOrder(id)` returns `Filled`
while token movements are still pending. An integrator reading `getOrder` from inside a token
hook would observe a settled status against unsettled balances. This is inherent to CEI and is
named here rather than removed.

## 8. Naive reference: rules, frozen

`NaiveEscrow` is a style baseline, not a security baseline. It implements this specification
exactly, differing only in the style choices below. The rules were fixed before either
implementation was written, and the artifact is committed before the optimized contract, so a
baseline cannot be tuned against the optimized results. Freezing both is the only thing that
makes the gas comparison mean something.

`NaiveEscrow` must:

1. Implement this specification exactly: same signatures, events, state machine, token class,
   observed-delta rule, and CEI ordering. Reverts use the same conditions with a different
   encoding (string reasons rather than custom errors); the shared suite asserts the condition
   through harness hooks without naming a selector or a string.
2. Use one storage slot per field: six slots.
3. Use `require(cond, "STRING")`, no custom errors.
4. Use `memory` for reference-type parameters, never `calldata`.
5. Use `public` visibility on entry points, never `external`.
6. Contain no assembly, with one exception: a minimal revert-bubbling block in the transfer
   wrapper, since Solidity cannot re-propagate arbitrary revert data without it and 5.1 makes
   bubbling normative.

Neither implementation may be tuned against the other's results after commit.

## 9. Threat model

Escrow-specific, not a generic checklist. Each threat carries a named, reasoned disposition.
The full table is in `SECURITY.md`. The two dispositions worth stating here:

- **Frontrunning `fill` is accepted, not fixed.** An open escrow is fillable by whoever is
  ordered first. That is the product. A designated-taker variant is a specification change, not
  a security patch.
- **The callback-token re-entrancy on `create` is disclosed, not mitigated.** It is out of the
  declared token class. Defending an out-of-class token with an `isContract` check or a guard
  would import the complexity and per-call gas this design rejects. Recorded so the exclusion
  rests on a true statement.

## 10. Named edge cases

Every case has a named test. This list is the test plan.

| # | Case | Expected |
| --- | --- | --- |
| E1 | `tokenA == tokenB` | Succeeds. Same-token swap at a ratio. |
| E2 | Maker fills their own order | Succeeds. No self-fill check exists or is wanted. |
| E3 | tokenA returns nothing from `transfer` | Succeeds. Wrapper accepts empty returndata. |
| E4 | tokenB returns `false` from `transferFrom` | Reverts `TransferFailed`. No silent success. |
| E5 | tokenA reverts on `transfer` | The whole transaction reverts. |
| E6 | Fee-on-transfer tokenA | Order records the observed delta. INV-1 holds. |
| E7 | Malicious tokenB re-enters `fill` on the same id | Reverts `OrderNotOpen`. |
| E8 | Malicious tokenB re-enters `fill` on a different id | Succeeds. Harmless. INV-1 holds. |
| E9 | Malicious tokenB re-enters `cancel` | Reverts `OrderNotOpen` or `NotMaker`. |
| E10 | Unsolicited donation of tokenA to the escrow | INV-1 holds. Donation is unrecoverable, documented. |
| E11 | `fill` on id 0 | Reverts `OrderNotOpen(0)`. |
| E12 | `fill` on an id above `nextId` | Reverts `OrderNotOpen(id)`. |
| E13 | Non-maker calls `cancel` on a `Filled` order | Reverts `OrderNotOpen`, not `NotMaker`. |
| E14 | `amountA` or `amountB` is 0 | Reverts `ZeroAmount()`. |
| E15 | Observed delta is 0 despite non-zero `amountA` | Reverts `ZeroAmount()`. |
| E16 | Maker has not approved tokenA | Reverts. Not the contract's error to catch. |
| E17 | `fill` at book size 1 against book size 10,000 | Identical gas. Asserts equality, publishes neither number. |
| E18 | `tokenA` or `tokenB` is `address(0)` | Reverts `ZeroAddress()`. |
| E19 | Observed delta exceeds `uint128` max | Reverts `AmountOverflow()`. |
| E20 | Malicious tokenB re-enters `create` from inside a `fill` | Succeeds, harmless. The outer order settles untouched; the re-entrant order opens at a fresh id. |

## 11. Toolchain, pinned

| Component | Pin |
| --- | --- |
| Foundry (upstream) | `v1.7.1`, commit `4072e48705af9d93e3c0f6e29e93b5e9a40caed8`. Not `stable`. |
| solc | `0.8.36`, pinned exactly |
| `evm_version` | `cancun`, explicit. solc 0.8.36 defaults to `osaka`; do not inherit. |
| Optimizer | on, `optimizer_runs = 200` |
| `forge-std` | `v1.16.2`, commit `bf647bd6046f2f7da30d0c2bf435e5c76a780c1b` |

Monad gas figures in `performance/` were measured with the Monad Foundry fork
`v1.7.1-monad-v1.0.0` and are read from transaction receipts, not from `forge`'s gas report.
See `performance/` for why.

## 12. Out of scope

Partial fills. Order expiry and deadlines. Designated takers. Order books, matching, and
off-chain signatures. Fees. Oracles. Arbiters. Admin, pause, upgrade. Each is a candidate for a
future specification, not a gap in this one. Two of them, deadlines and arbitration, are now
realized in the sibling variants (`../deposit-escrow/` and `../arbitrated-escrow/`); they stay
out of scope for this base contract by design.
