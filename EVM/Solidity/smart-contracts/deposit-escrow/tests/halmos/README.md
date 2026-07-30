# Formal verification (Halmos)

Symbolic proofs of the deposit escrow's core properties, over the full input range rather than a
fuzzed sample. Same tool and pattern as the base escrow's `smart-contracts/escrow/tests/halmos/`:
[Halmos](https://github.com/a16z/halmos) 0.3.3 runs each `check_*` function symbolically and
discharges the assertions with an SMT solver. The forge suites (`test_*`, `invariant_*`) are not
run here.

The token is the compliant `MockERC20`; amounts, deadlines, callers, and `block.timestamp` (via
`vm.warp` of a symbolic value) are left symbolic.

| Property | Statement |
| --- | --- |
| `check_open_conserves_and_records` | open pulls exactly `amount`, records it, sets Funded |
| `check_release_pays_payee` | payer release pays the payee exactly and drains the escrow |
| `check_refund_pays_payer` | refund before the deadline returns the amount to the payer |
| `check_claim_after_deadline_pays_payee` | claim at/after the deadline pays the payee, any caller |
| `check_claim_never_reverts_after_deadline` | liveness (INV-6): a Funded agreement past its deadline is always claimable |
| `check_release_only_payer` | only the payer can release |
| `check_refund_only_payer_before_deadline` | refund only for the payer and only before the deadline |
| `check_claim_before_deadline_reverts` | claim before the deadline always reverts |
| `check_open_rejects_zero_amount` | open rejects a zero amount |

The liveness proof is the one worth calling out: it establishes that no agreement can be stranded
after its deadline, which a fuzzer samples but does not prove.

## Running

On Windows, pass a solver explicitly (Halmos has no managed solver download there):

```
pip install halmos==0.3.3
halmos --function check --contract DepositEscrowSymbolic --solver-command /path/to/z3
```

On Linux, Halmos fetches a solver on first use. CI runs it in the `formal` job at the repository
root.
