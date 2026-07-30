# Formal verification (Halmos)

Symbolic proofs of the escrow's core properties. The forge suite in the parent directory
samples inputs with a fuzzer; this suite proves the same kind of statements for every input in
range by handing each one to an SMT solver. A pass here is a proof under the stated
assumptions, not a sample.

Tool: [Halmos](https://github.com/a16z/halmos) 0.3.3, a symbolic execution engine for Foundry
tests. It compiles the project with the same `forge build`, then runs each `check_*` function
symbolically and discharges the assertions with an SMT solver.

## What is proven

`EscrowSymbolic.t.sol` is abstract and address-driven, the same shape as `EscrowSpec` and
`EscrowInvariants`: one spec, both implementations. `CascEscrowSymbolic` and
`NaiveEscrowSymbolic` supply `deployEscrow` and run the identical property set. Seven properties
times two implementations is 14 proofs.

The token is fixed to the compliant `MockERC20` (SPEC section 5.1 standard class). Amounts, and
where it matters the caller, are left symbolic. Halmos executes the token bytecode symbolically
as well, so the `balanceOf` reads, the `transferFrom`, and the observed-delta subtraction inside
`create` are all under the solver rather than concretized.

| Property | Statement | Maps to |
| --- | --- | --- |
| `check_create_conserves_and_records_exact` | A successful create pulls exactly `amountA` into the escrow and stores that same number. Observed-delta is exact on the standard token. | INV-1, SPEC 5.2 |
| `check_fill_conserves_both_legs` | A fill pays `amountB` of tokenB to the maker, sends `amountA` of tokenA to the taker, and lowers the escrow's tokenA balance by exactly `amountA`. Nothing is stranded. | SPEC 2, 7 |
| `check_cancel_restores_maker` | A maker cancel returns the full `amountA` to the maker and empties the escrow of it. | SPEC 2 |
| `check_cancel_only_maker` | For every caller other than the maker, cancel of an Open order reverts and leaves it Open. | SPEC 2.1 |
| `check_filled_is_absorbing` | Once Filled, a second fill and any cancel both revert, for every caller. | INV-2 |
| `check_cancelled_is_absorbing` | Once Cancelled, any fill and any second cancel both revert, for every caller. | INV-2 |
| `check_create_rejects_zero_amount` | create reverts when either amount is zero, so no Open order carries a zero amount. | INV-3 |

## What is out of scope, and why

Fee-on-transfer and returns-nothing tokens, the `uint128` overflow boundary, and reentrancy
stay with the forge suite (`EscrowInvariants`, `EscrowDifferential`, named tests E7 through E9).
Those need concrete adversarial bytecode or a 10,000-order book that symbolic execution does not
price well. The division is the same one `SUITE_STRENGTH.md` draws between the differential arm
and the spec arm. An absence here is a scope boundary, not a gap: the forge suite owns those
input classes.

## The suite is not vacuous

A symbolic suite passes for free if its assumptions contradict each other, because then no input
reaches the assertion. This was checked the same way `SUITE_STRENGTH.md` checks the fuzzing
harness with its no-mutation baseline. A temporary probe asserted a false statement, that a
create pulling a positive amount leaves the escrow balance unchanged. Halmos returned a
counterexample (`amountA = amountB = 2**128 - 1`) rather than a pass, which shows the
assumptions are satisfiable and the solver reaches and tests the assertions. The probe was
removed after it failed as required.

## Running

Halmos drives a command-line SMT solver over SMT-LIB2. Install it, point it at a solver, and run
each implementation:

```
pip install halmos==0.3.3
halmos --function check --contract CascEscrowSymbolic
halmos --function check --contract NaiveEscrowSymbolic
```

On Linux, Halmos fetches a solver on first use. On Windows it has no managed solver download, so
pass one explicitly with `--solver-command /path/to/z3` (any recent z3 works; these queries do
not depend on the version). CI runs both implementations on Linux with the system `z3`, at the
repository root under `.github/workflows/evm-solidity-escrow-ci.yml`, in the `formal` job.
