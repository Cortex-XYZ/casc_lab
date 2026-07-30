# Formal verification (Halmos)

Symbolic proofs of the arbitrated escrow's core properties, over the full input range rather than
a fuzzed sample. Same tool and pattern as the base escrow's `smart-contracts/escrow/tests/halmos/`:
[Halmos](https://github.com/a16z/halmos) 0.3.3 runs each `check_*` function symbolically. The
forge suites are not run here.

Agreements use a single symbolic-amount milestone so the `open` loop is bounded. Amounts,
deadlines, times, and callers are symbolic; the arbitrator is a concrete zero-fee `MockArbitrator`
executed symbolically like the token.

| Property | Statement |
| --- | --- |
| `check_open_conserves` | open records the observed amount and holds it, status Active |
| `check_release_pays_payee` | releasing the milestone pays the payee exactly, status Resolved |
| `check_release_only_payer` | only the payer can release |
| `check_claim_after_deadline_pays_payee` | after the deadline anyone can claim the remainder for the payee |
| `check_claim_never_reverts_after_deadline` | liveness: an Active agreement past its deadline is always claimable |
| `check_claim_before_deadline_reverts` | the payee cannot claim early |
| `check_rule_payee_pays_payee` | ruling 1 pays the remainder to the payee |
| `check_rule_payer_refunds_payer` | ruling 2 refunds the remainder to the payer |
| `check_rule_only_arbitrator` | only the agreement's arbitrator can rule |
| `check_dispute_only_party` | only the payer or payee can dispute |
| `check_timeout_refunds_payer` | after the dispute deadline the payer reclaims the remainder |

The two liveness proofs, claim-after-deadline and timeout-refund, are the ones worth calling out:
together they establish that neither a silent payer nor a silent arbitrator can strand funds.

## Running

On Windows, pass a solver explicitly (Halmos has no managed solver download there):

```
pip install halmos==0.3.3
halmos --function check --contract ArbitratedEscrowSymbolic --solver-command /path/to/z3
```

On Linux, Halmos fetches a solver on first use. CI runs it in the `formal` job at the repository
root.
