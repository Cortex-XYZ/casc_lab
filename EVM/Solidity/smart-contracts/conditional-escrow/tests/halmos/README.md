# Formal verification (Halmos)

Symbolic proofs of the conditional escrow's core properties, over the full input range rather than a
fuzzed sample. Same tool and pattern as the sibling variants' `tests/halmos/`:
[Halmos](https://github.com/a16z/halmos) 0.3.3 runs each `check_*` function symbolically and
discharges the assertions with an SMT solver. The forge suites (`test_*`, `invariant_*`) are not run
here.

Both token legs are the compliant `MockERC20`; the oracle seam is a `MockCondition` whose met flag
is left symbolic; amounts and callers are symbolic.

| Property | Statement |
| --- | --- |
| `check_create_conserves_and_records` | create pulls exactly `amountA`, records it and the condition, sets Open |
| `check_fill_met_conserves` | with the condition met, fill swaps exactly: tokenB to maker, tokenA to taker |
| `check_fill_respects_condition` | fill succeeds exactly when the condition is met, else reverts and stays Open |
| `check_cancel_returns_to_maker` | maker cancel returns tokenA exactly and moves to Cancelled |
| `check_cancel_only_maker` | only the maker can cancel |
| `check_create_rejects_zero_amount` | create rejects a zero `amountA` |

The condition-gate proof is the one worth calling out: with a symbolic met flag, it establishes that
the condition is the sole gate on settlement, which a fuzzer samples but does not prove.

## Running

On Windows, pass a solver explicitly (Halmos has no managed solver download there):

```
pip install halmos==0.3.3
halmos --function check --contract ConditionalEscrowSymbolic --solver-command /path/to/z3
```

On Linux, Halmos fetches a solver on first use. CI runs it in the `formal` job at the repository
root.
