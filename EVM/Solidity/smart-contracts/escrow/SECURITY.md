# Security

Assessed, never certified. Not audited. This document states what was assessed, against which
standard, and what the assessment found, including one real finding that is disclosed rather
than fixed.

An assessment is a claim from reading code and running tools against a published standard. A
certification is a claim by a third-party security reviewer. This project is the first, not the
second. The distinction holds throughout: "assessed against EthTrust v3", never "certified".

## Threat model

Escrow-specific, not a generic EVM checklist. Each threat carries a named disposition.

| Threat | Actor | Disposition |
| --- | --- | --- |
| Double fill | taker | Mitigated. Status written before any external call. |
| Fill after cancel, cancel after fill | anyone | Mitigated. Status check, transition table. |
| Cancel by non-maker | anyone | Mitigated. Maker check. |
| Reentrancy via malicious token on `fill` or `cancel` | tokenA or tokenB | Mitigated. Checks-Effects-Interactions, tested with a re-entering token. |
| Read-only reentrancy | integrator | Disclosed, not mitigated. Inherent to CEI. |
| Fee-on-transfer tokenA drains other orders in the same token | maker | Mitigated. Observed delta. Would be a real fund loss without it. |
| Rebasing tokenA | maker | Unmitigated. Excluded by declaration. No accounting can track a balance that moves without a transfer. |
| Callback token re-enters `create` and inflates an order | maker, using a token they control | Out of declared class. Excluded by declaration, not by mechanism. Reproduced. See the finding below. |
| Silent transfer failure (no return value) | token | Mitigated. SafeERC20-style wrapper. |
| Unsolicited donation breaks accounting | anyone | Mitigated. INV-1 is `>=`. |
| Zero-amount or zero-address griefing | maker | Mitigated. Rejected at `create`. |
| Order id collision or reuse | n/a | Mitigated. Monotonic counter, id 0 reserved. |
| Unbounded gas growth with book size | anyone | Mitigated by construction. Mapping, no arrays. |
| Frontrunning `fill` | searcher | Accepted. Not a bug. An open escrow is fillable by whoever is ordered first. That is the product. A designated taker is a specification change. |
| Admin key compromise | n/a | Not applicable. There is no admin. |

## EthTrust v3 assessment

Assessed against the EEA EthTrust Security Levels v3 checklist
(https://entethalliance.org/specs/ethtrust-sl/v3/checklist.html, accessed 2026-07-23), one row
per requirement. Both implementations are assessed together. The full per-requirement table
lives with the working notes; the counts are:

| Level | Pass | N/A | Deviation, documented | Disclosed, not mitigated | Fail |
| --- | ---: | ---: | ---: | ---: | ---: |
| **[S]**, 22 requirements | 18 | 2 | 2 | 0 | **0** |
| **[M]**, 25 requirements | 14 | 8 | 2 | 1 | **0** |
| **[Q]**, 24 requirements | not claimed | not claimed | not claimed | not claimed | 0 |

The [Q] level is not claimed (see below), so its breakdown is not tallied. Zero requirements
across all levels are dispositioned Fail. The non-clean rows, each named:

- **[S] No `assembly {}`** and **[M] Document Special Code Use**: one assembly block, in the
  transfer wrapper, re-throwing the returndata of a failed call and nothing else. Solidity
  cannot re-propagate arbitrary revert data without it, and bubbling is normative. Documented.
- **[S] Use Checks-Effects-Interaction**: `fill` and `cancel` are CEI; `create` is not and
  cannot be (SPEC 7). Documented, with the residual named below.
- **[M] Verify Exact Balance Checks** and **[M] Protect External Calls**: the observed-delta
  read spans the token pull, reachable only by an out-of-class callback token; external calls
  go to caller-specified token addresses, which an escrow cannot avoid. Both documented.
- **[M] Avoid Read-only Re-entrancy Attacks**: disclosed, not mitigated. Between the status
  write and the transfers in `fill`, `getOrder` returns `Filled` against unsettled balances.
  Inherent to CEI, named in SPEC 7.

**The [Q] level is not claimed.** Its first requirement inherits the disclosed read-only
reentrancy row, so the level cannot be claimed clean, and it is not.

## Static analysis: Slither

Slither `0.11.5` over both implementations:

```
slither . --filter-paths "test|lib|spike" --exclude-dependencies
```

Thirteen results, every one dispositioned. Twelve are informational or by-design: strict
equality on the observed-delta zero check (the specified rule), an event emitted after the
token pull (forced, because the event carries the observed amount), the one authorized assembly
block, and the low-level calls the SafeERC20-style wrapper requires. One is a real finding.

## Finding: `create` is not reentrancy-safe against callback tokens

Reproduced on both implementations. Disclosed, not fixed. This is the honest core of the
security story, so it is stated in full rather than softened.

`create` is not Checks-Effects-Interactions and cannot be: the observed-delta rule (SPEC 5.2)
requires the token pull, an external call, before the deposited amount is known and therefore
before the order can be written. A token with a transfer callback, re-entering `create` from
inside `create`'s own `transferFrom`, opens a second order in the same token. The inner order's
deposit lands in the escrow balance before the outer `balanceOf` is read, so the outer order's
observed delta absorbs it. The outer order records more than its maker deposited, and INV-1
does not hold. The attacker chooses the size of the inflation.

Reproduced with mocks already in the suite (`ReenteringERC20` in create mode), on both
implementations:

| | CascEscrow | NaiveEscrow |
| --- | ---: | ---: |
| maker actually deposited | 100e18 | 100e18 |
| outer order `amountA` | 100e18 + 1 | 100e18 + 1 |
| INV-1 shortfall | 1 | 1 |

The one unit is the smallest demonstration, not the bound.

**Why it is disclosed rather than fixed.** Callback tokens (ERC777 and similar) are out of the
declared token class (SPEC 5.3), so a contract that misbehaves only under an excluded token is
behaving as specified. What was wrong was an earlier version of the spec that justified the
exclusion by claiming Checks-Effects-Interactions made such tokens harmless. That claim is
false for `create`, and the spec was corrected to state the exclusion plainly and name this
mechanism in the threat model. Defending an out-of-class token with an `isContract` check, a
registry lookup, or a guard on `create` would import exactly the complexity and per-call gas
this design rejects, to protect a token class the spec already excludes. The disposition is to
fix the argument, not the code.

**What a downstream integrator should take from this.** If you deploy this escrow and expose it
to arbitrary tokens, screen out callback tokens (ERC777 and similar) at your integration layer,
or accept the disclosed risk explicitly. The permissionless contract does not screen them and
does not claim to.

## Reporting a vulnerability

This is research code under active development. If you find a security issue, open an issue in
the repository describing it, or raise it with the maintainers before public disclosure if it
affects deployed funds. There is no bug bounty and no formal disclosure SLA at this stage.
