# Compliance customization guide

For a library, compliance is not one integration, it is an extension surface with a hard boundary
running through it. This page documents the full menu of what a developer can gate on-chain, the
standards that shape those gates, the regimes that create the duties, and exactly how a developer
plugs a compliance rule in, so nobody has to change the escrow to make a permissioned deployment.

The boundary is the whole subject. A contract can gate on what a registry or a list asserts about an
address. It cannot know a person, a jurisdiction, or an intent. Most of what a regulator requires
(KYC, sanctions screening of the human, Travel Rule data, monitoring, reporting) lives off-chain, at
the operator, no matter what the contract does. This guide draws that line explicitly and shows what
falls on each side.

This is orientation for engineers, not legal advice. The regimes and standards below are summarized
from public materials, with primary sources listed at the end. A real deployment needs its own
counsel for its own jurisdiction and asset.

What is on this page:

1. The one extension point
2. The line: on-chain enforceable versus off-chain duty
3. What you can gate on: the on-chain checks
4. The standards landscape
5. ERC-3643 architecture, the recommended shape
6. The regime landscape (region map)
7. The customization knobs
8. Combinations that make sense (recipes)
9. Choosing a compliance posture: a decision guide
10. How a developer plugs in
11. Security and legal checklist
12. Sources

## 1. The one extension point

The base escrow in `../smart-contracts/escrow/` is permissionless by design: no admin, no allowlist,
no freeze, no identity registry, and it enforces none of the regimes below. Compliance enters the
family at a single seam, in the institutional variant, checked before funds move. The library exposes
it as one small interface, and everything jurisdiction-specific lives behind it.

```solidity
interface ICompliance {
    function canTransfer(address from, address to, uint256 amount) external view returns (bool);
}
```

This is the ERC-3643 transfer-eligibility check reduced to the one question an escrow needs to ask. A
developer adds compliance by writing or pointing at a contract that implements `ICompliance`. The
escrow calls `canTransfer` and proceeds only if it returns true. The escrow never learns which
registry, which claim, or which jurisdiction rule produced the answer.

This seam is implemented in `../smart-contracts/arbitrated-escrow/`: the `ArbitratedEscrow` contract
takes a `compliance` address in `OpenParams`, and `open` calls `canTransfer(msg.sender, payee, total)`
before it accepts a deposit. Address zero means no gate, so the same contract serves a permissioned
deployment and a permissionless one without a code change. This is covered at 100% test coverage with
a `MockCompliance` allowlist.

## 2. The line: on-chain enforceable versus off-chain duty

State this plainly so a deployment does not over-promise what a contract can do.

```mermaid
flowchart LR
    subgraph OnChain["On-chain: the contract enforces"]
      A["canTransfer gate"] --> B["allowlist, identity, caps, sanctions list"]
    end
    subgraph OffChain["Off-chain: the operator's duty"]
      C["KYC of the person"]
      D["Travel Rule data"]
      E["monitoring and reporting"]
    end
    OnChain -. "gates on what a list asserts,<br/>not who the person is" .-> OffChain
```

- **On-chain and enforceable.** An address allowlist, an identity-registry gate, a claim check, an
  investor cap, a lock-up window, and an on-chain sanctions address list. These are facts about an
  address, and `canTransfer` can decide them in a `view` call.
- **Off-chain and the operator's duty.** KYC of the human, Travel Rule originator and beneficiary
  data, sanctions screening of the person behind an address, transaction monitoring, and regulatory
  reporting. A contract cannot perform any of these; it can only gate on what an identity registry or
  a screening oracle has already asserted about an address.

A recent US ruling sharpens why the duty sits with the operator, not the immutable contract. In
November 2024 the Fifth Circuit held that immutable smart contracts are not "property" a sanctions
authority can designate, because no one can change, delete, or control them once deployed, and OFAC
removed Tornado Cash from the SDN list on 21 March 2025. The practical reading for a permissionless
escrow: the contract itself is not the compliance actor, the operator who exposes it to users is.

The compliance value of this library is that split done honestly, not a claim that code satisfies a
regime by itself.

## 3. What you can gate on: the on-chain checks

An escrow release can be conditioned on more than an allowlist.

| Check | Question it answers | Where the answer comes from |
| --- | --- | --- |
| Address allowlist | Is this address approved to take part | An operator-managed list |
| Identity claim | Does this address hold a valid KYC or accreditation claim | An ERC-3643 identity registry over ONCHAINID |
| Jurisdiction / geo rule | Is this address allowed given its recorded country | A claim topic plus a compliance module |
| Investor cap | Would this transfer exceed a holder count or a per-holder limit | A compliance module counting holders |
| Lock-up / vesting window | Is the transfer inside a permitted time window | A compliance module with a time rule |
| Sanctions address screen | Is either party on a blocked-address list | An on-chain screening list or oracle |
| Transfer-restriction code | Is this transfer permitted, and if not why | An ERC-1404 `detectTransferRestriction` reason code |

Each is a rule inside a compliance contract behind the one seam, not a change to the escrow.

## 4. The standards landscape

Different standards make different trust and enforcement trade-offs. A compliance contract wraps
whichever one fits, and all of them reduce to the same `canTransfer` question at the escrow's seam.

| Standard | Model | Best for | Enforcement |
| --- | --- | --- | --- |
| ERC-3643 (T-REX) | On-chain identity plus modular compliance | Regulated, permissioned real-world assets | Automated pre-transfer check against ONCHAINID claims |
| ERC-1400 | Partitioned security token, document-based | Security tokens needing tranches and off-chain certificates | Mix of on-chain partitions and off-chain document validation |
| ERC-1404 | Simple restricted transfer | A lightweight restriction with a human-readable reason | `detectTransferRestriction` returns a reason code |
| CMTAT | Swiss CMTA framework | Swiss-law securities, pause and freeze | On-chain controls with an issuer role |
| Plain allowlist | An operator mapping of approved addresses | A minimal permissioned deployment with no identity stack | A single mapping check |

ERC-3643 is the first permissioned token standard merged into the Ethereum EIP repository, and it
checks eligibility automatically on-chain rather than validating off-chain documents, which is why it
is the recommended shape for a compliant escrow deployment. ERC-1404 is the lightest option when all
you need is a restriction with a reason string.

## 5. ERC-3643 architecture, the recommended shape

ERC-3643 separates identity, rules, and token logic into distinct contracts rather than one monolith,
which is what lets an escrow point one seam at the whole apparatus. The pieces:

- **ONCHAINID.** An on-chain identity contract a user deploys, holding keys and claims. It is the
  identity a registry maps an address to.
- **Identity registry.** Maps each wallet to a verified ONCHAINID and the claims it holds, so a
  transfer check can ask whether an address is a known, eligible participant.
- **Modular compliance (`IModularCompliance`).** The transfer rules, as swappable modules:
  geographic restriction, holder caps, lock-ups. Rules are added or changed without redeploying the
  token or the escrow.
- **Trusted-issuers registry.** Lists which signers may issue the identity claims the registry
  trusts, so eligibility is not self-asserted.

A compliance contract that implements the escrow's `canTransfer` delegates to this stack: it asks the
identity registry whether both parties are verified and runs the modular-compliance rules, then
returns the boolean. The escrow stays out of identity entirely.

## 6. The regime landscape (region map)

Each region splits into an on-chain enforceable part and an off-chain duty. The contract enforces the
first through the seam; the operator owns the second. Summarized from public materials, current to
July 2026, and needing counsel before a deployment relies on any of it.

| Region | Enforceable on-chain (through `canTransfer`) | Off-chain duty on the operator |
| --- | --- | --- |
| EU | An identity or allowlist gate for eligibility. | MiCA CASP authorization: the transitional window closed 1 July 2026, so operating without authorization can no longer rely on transitional arrangements. The EU Transfer of Funds Regulation Travel Rule applies from 30 December 2024 with a zero threshold for CASP-to-CASP transfers. Asset classification where a token is an EMT or ART. |
| US | OFAC blocked-address screening, as a module that refuses listed addresses. | FinCEN money-services-business registration and state money-transmission rules; full KYC as an obliged entity; a risk-based approach to mixer-linked funds even after the Tornado Cash delisting. |
| UK | An eligibility gate. | The FCA cryptoasset regime and financial-promotion rules. |
| Singapore | An eligibility gate. | Monetary Authority of Singapore licensing under the Payment Services Act. |
| Global baseline | Address screening and identity gating. | FATF Recommendation 16, the Travel Rule: originator and beneficiary information travels with qualifying transfers between obliged entities. The FATF default threshold is USD/EUR 1,000; the US sets USD 3,000; the EU sets zero. |

## 7. The customization knobs

Inside a compliance contract these are the settings a developer chooses. Each is an independent
module, and a deployment combines several.

- **Gate or no gate.** Point the seam at a compliance contract for a permissioned deployment, or
  leave it at address zero to stay permissionless.
- **Identity source.** An ERC-3643 identity registry over ONCHAINID, a plain operator allowlist, or a
  third-party attestation. The heavier the asset's regulation, the stronger the identity source.
- **Claim topics required.** Which claims a participant must hold: KYC passed, accreditation, country
  of residence, an institutional qualification.
- **Jurisdiction rule.** Allow-list or deny-list of recorded countries, checked as a module.
- **Holder and amount limits.** A maximum holder count, a per-holder cap, a minimum ticket size.
- **Time rules.** Lock-up and vesting windows that gate when a transfer is permitted.
- **Sanctions source.** An on-chain blocked-address list or a screening oracle, refreshed on the
  operator's schedule, checked for both parties.
- **Which parties are checked.** Payer only, payee only, or both. An escrow usually checks both,
  since value moves between them.
- **Failure reason.** A plain boolean, or an ERC-1404-style reason code so a front end can tell a
  user why a transfer was refused.

## 8. Combinations that make sense (recipes)

A knob on its own is not a design. These are combinations that fit a real escrow deployment. Each
names the identity source, the rules, and the non-negotiable guards.

- **Permissioned real-world-asset escrow.** Both parties must be verified investors for a tokenized
  security or fund. An ERC-3643 compliance contract behind the seam: identity registry over ONCHAINID,
  a KYC claim plus an accreditation claim, a jurisdiction allow-list, and a holder cap. Guards: trust
  only claims from the trusted-issuers registry, check both parties, keep no personal data on-chain.
  The standard institutional deployment.

- **Sanctions-only gate, otherwise open.** Keep the escrow broadly usable but refuse blocked
  addresses. A minimal compliance contract that checks both parties against an on-chain OFAC-derived
  list and returns false on a hit, with no identity stack. Guards: refresh the list on a defined
  schedule, and understand this screens an address, not the human.

- **Jurisdiction-restricted offering.** A token that may only move among residents of permitted
  countries. A compliance contract reading a country claim from the identity registry against an
  allow-list module. Guards: a missing or expired country claim must fail closed, not open.

- **Lock-up during a vesting period.** Escrowed value that may not settle before a date. A
  time-rule module that returns false until the window opens, composed with the identity check.
  Guards: source the time from block timestamp with the same caveats the base escrow documents.

- **Lightweight allowlist pilot.** An early permissioned pilot with no full identity infrastructure.
  A plain operator-managed allowlist mapping behind the seam, upgraded to ERC-3643 later without
  touching the escrow. Guards: the allowlist is an operator trust assumption, so document who controls
  it.

- **Reason-coded refusal for a front end.** The same checks as any recipe above, but the compliance
  contract also exposes an ERC-1404 `detectTransferRestriction` so a client can show the user why a
  fill would be refused before they try. Guards: keep the reason strings free of personal data.

## 9. Choosing a compliance posture: a decision guide

| Your deployment | Use | Identity source |
| --- | --- | --- |
| Permissionless, no regulated asset | No gate (address zero) | None |
| Regulated security or fund, verified investors | ERC-3643 modular compliance | Identity registry over ONCHAINID |
| Broadly open but must exclude blocked addresses | Sanctions-only module | On-chain screening list |
| Residents of specific countries only | Jurisdiction allow-list module | Country claim in the registry |
| Early pilot, minimal infrastructure | Plain allowlist | Operator mapping |
| A front end that must explain refusals | Any of the above plus ERC-1404 reason codes | As chosen |

## 10. How a developer plugs in

The recipe is the same for every regime:

1. Write a contract that implements `ICompliance`, or point at an existing ERC-3643 compliance
   contract.
2. Inside it, ask the identity registry and run the modules (identity, jurisdiction, caps, lock-ups,
   sanctions), then return the boolean. Fail closed on a missing or expired claim.
3. Pass its address in the escrow's open parameters. Address zero leaves the deployment
   permissionless; a real address makes it permissioned. No escrow code changes either way.

A minimal gate, showing the shape and the fail-closed default:

```solidity
contract AllowlistCompliance is ICompliance {
    mapping(address => bool) public allowed;

    function canTransfer(address from, address to, uint256) external view returns (bool) {
        return allowed[from] && allowed[to]; // both parties; absent means false, so it fails closed
    }
}
```

An ERC-3643-backed gate replaces the mapping with calls to an identity registry and modular
compliance, but the seam the escrow sees is unchanged. To bring an in-house or third-party compliance
system, implement the same interface over your own reader. There is nothing to register with the
escrow; a compliance contract is just an address the order points at.

## 11. Security and legal checklist

Every compliance gate should:

- Fail closed. A missing, expired, or unreadable claim must return false, never default to allowing
  the transfer.
- Check both parties where value moves between them, not just the caller.
- Trust claims only from a trusted-issuers registry, so eligibility cannot be self-asserted.

- Keep no personal data on-chain. Store addresses, claims, and codes; keep identity off-chain, which
  is the GDPR-appropriate posture and matches the base escrow, which stores only addresses and
  amounts.
- Refresh a sanctions or screening list on a defined schedule, and treat an on-chain screen as gating
  an address, not clearing the human behind it.

Every deployment should keep the boundary honest:

- The contract gates on what a registry or list asserts; it does not perform KYC, Travel Rule
  exchange, monitoring, or reporting, which remain the operator's duty off-chain.
- An immutable, permissionless escrow is not itself the compliance actor; the operator who exposes it
  to users carries the regime obligations, as the Tornado Cash ruling and delisting underline. Do not
  market on-chain gating as satisfying a regime by itself.
- The identity registry and any screening oracle are trust assumptions. A compromised or stale
  registry is a compliance failure the escrow cannot detect, so treat the registry's security as part
  of the deployment's security.

These settings separate a permissioned escrow that honestly enforces what a contract can from one
that over-promises what code can do. The library's job is to make compliance a small, swappable choice
behind one seam, and to keep the base escrow permissionless and out of the identity business entirely.

## 12. Sources

- ERC-3643, T-REX token for regulated exchanges: https://eips.ethereum.org/EIPS/eip-3643
- ERC-3643 official smart-contract suite: https://github.com/ERC-3643/ERC-3643
- ERC-3643 compliance management: https://docs.erc3643.org/erc-3643/smart-contracts-library/compliance-management
- Introduction to ERC-3643 (identity registry, ONCHAINID, modular compliance):
  https://www.chainalysis.com/blog/introduction-to-erc-3643-ethereum-rwa-token-standard/
- Security token standards compared (CMTAT, ERC-1400, ERC-3643):
  https://www.taurushq.com/blog/security-token-standards-compared-cmtat-solidity-code-vs-erc-1400-vs-erc-3643/
- MiCA, Regulation (EU) 2023/1114 on markets in crypto-assets (the transitional regime is Article 143):
  https://eur-lex.europa.eu/legal-content/EN/TXT/?uri=CELEX:32023R1114
- Transfer of Funds Regulation, Regulation (EU) 2023/1113, the EU crypto Travel Rule:
  https://eur-lex.europa.eu/legal-content/EN/TXT/?uri=CELEX:32023R1113
- FATF Recommendation 16, the Travel Rule, the international standard behind the TFR:
  https://www.fatf-gafi.org/en/topics/fatf-recommendations.html
- OFAC delisting of Tornado Cash, US Department of the Treasury, 21 March 2025:
  https://home.treasury.gov/news/press-releases/sb0057
- Van Loon v. Department of the Treasury, US Court of Appeals for the Fifth Circuit, 26 November 2024,
  holding that immutable smart contracts are not property under IEEPA:
  https://www.ca5.uscourts.gov/opinions/pub/23/23-50669-CV0.pdf
