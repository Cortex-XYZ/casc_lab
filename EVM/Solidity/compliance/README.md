# Compliance notes

Per-component regulatory annotations for the escrow. This is a documentation layer, not code.
There is no compliance logic in the contract: the escrow is permissionless, has no admin, no
allowlist, no freeze, and no identity registry, and it enforces none of the regimes below
on-chain. These notes tell an integrator what obligations attach to *them* when they deploy or
build on it.

This is orientation for engineers, not legal advice. Every regime below is summarized from
public materials; a real deployment needs its own counsel for its own jurisdiction and asset.

## The one sentence that matters

The contract moves tokens between a maker and a taker and enforces no identity, no
jurisdiction, and no screening. If you expose it to real users or regulated assets, the KYC,
sanctions, reporting, and asset-classification duties are yours, at your integration layer,
not the contract's.

```mermaid
flowchart LR
    subgraph OnChain["On-chain: the contract"]
      G["canTransfer gates an address"]
    end
    subgraph OffChain["Off-chain: the operator"]
      D["KYC, Travel Rule, monitoring, reporting"]
    end
    OnChain -. "the contract gates an address, the operator carries the rest" .-> OffChain
```

## Component-to-regime map

| Component | What it does | Regime that may attach | Where the duty sits |
| --- | --- | --- | --- |
| `create` / `fill` token movement | Transfers value between two parties | **FATF Travel Rule (Recommendation 16)**: obliged entities must pass originator and beneficiary information above a threshold for value transfers. | The integrator acting as a VASP, off-chain. The contract carries no identity fields to satisfy it and does not try. |
| Permissionless `fill` | Anyone may take an open order | **Sanctions / OFAC screening**: an operator must not facilitate transactions with sanctioned addresses. | The integrator's front end or relayer must screen participants. The contract does not, and cannot, screen callers. |
| On-chain order data (`OrderCreated` and `getOrder`) | Publishes maker, tokens, amounts immutably | **GDPR**: a tension between the right to erasure and immutable on-chain data. Personal data should not be written on-chain; keep identity off-chain and store only addresses. | The integrator's data design. The contract stores only addresses and amounts, no personal data, which is the correct posture. |
| The escrowed asset itself | tokenA / tokenB | **MiCA** (EU) where a token is a regulated instrument (asset-referenced or e-money token), and securities law where a token is a security. | The issuer and the integrator, by asset classification. The escrow is asset-agnostic and makes no classification. |
| Custody during escrow | The contract holds tokenA between `create` and `fill`/`cancel` | **Custody / money-transmission** rules in some jurisdictions treat holding third-party assets as a regulated activity. | The integrator's legal setup. Note the contract is non-custodial in the operator sense: no admin can move or freeze escrowed funds; only the maker (cancel) or a taker (fill) can. |

## What the contract's design already gives you

Some compliance-relevant properties are true by construction and worth stating, because they
reduce what an integrator must argue:

- **No privileged control.** No admin key can seize, freeze, or redirect escrowed funds. Custody
  risk is limited to the two counterparties and the code, not an operator.
- **Full auditability.** Every state change emits an event (INV-5), so the complete history of
  an order is reconstructable from logs for any reporting obligation.
- **No personal data on-chain.** Only addresses and amounts are stored, which is the
  GDPR-appropriate posture.

## What it does not give you, and you must add

- Identity, KYC, and Travel Rule information: not present, add off-chain.
- Sanctions screening of participants: not present, add at the integration layer.
- Jurisdiction or eligibility gating: not present in this base escrow, which is permissionless by
  design. The institutional variant `../smart-contracts/arbitrated-escrow/` adds exactly this as
  an optional ERC-3643-style `canTransfer` gate checked at open time: point it at an identity
  registry for a permissioned deployment, or leave it at address zero to stay permissionless.

## Full menu: the customization guide

This README is the component-to-regime orientation. For the complete menu, the one compliance seam
(`ICompliance.canTransfer`, built in the arbitrated variant), the on-chain checks, the standards
landscape (ERC-3643, ERC-1400, ERC-1404, CMTAT), the ERC-3643 architecture, the region map, the
recipes, the decision guide, and the security and legal checklist, see
[CUSTOMIZATION.md](CUSTOMIZATION.md).

Sources are regulatory explainers and primary texts cited inline, pending a primary-source and
counsel review before any deployment relies on them.
