# Solidity (EVM)

On-chain escrow for the EVM: a family of four contracts, one per trust model, built to a single
safety standard and verified with tests, invariants, and formal proofs.

Two parties settle value on-chain. What they trust to release it differs by use case, so the escrow
is a family rather than one contract with every option bolted on.

## The family at a glance

```mermaid
flowchart TD
    Q{"What authorizes release?"}
    Q -->|"the code alone"| E["escrow<br/>two-party atomic swap"]
    Q -->|"a review clock"| D["deposit-escrow<br/>confirm or timeout"]
    Q -->|"a neutral party"| A["arbitrated-escrow<br/>ERC-792 milestones"]
    Q -->|"an external fact"| C["conditional-escrow<br/>oracle-gated fill"]
    E --> S["One safety model:<br/>observed-delta, CEI, SafeERC20, uint128"]
    D --> S
    A --> S
    C --> S
```

Each variant is a self-contained Foundry project. Read
[smart-contracts/VARIANTS.md](smart-contracts/VARIANTS.md) to choose one.

## Verification bar

Every variant is held to the same standard, not just compiled and shipped.

| Variant | Tests | Coverage | Formal proofs (Halmos) |
| --- | --- | --- | --- |
| escrow | 81 | 100% | 14 |
| deposit-escrow | 29 | 100% | 9 |
| arbitrated-escrow | 40 | 100% | 11 |
| conditional-escrow | 45 | 100% | 6 |

Each also carries invariant tests, differential tests, and mutation testing. Assessed against each
`SPEC.md`; not independently audited.

## Quickstart

```bash
cd smart-contracts/escrow
forge test          # 81 passing
forge coverage      # 100% lines and branches
```

Foundry `v1.7.1`, solc `0.8.36`. `forge-std` is vendored per variant, so a fresh clone builds with no
extra install.

## Extension surfaces

The escrow stays small. Everything else plugs in behind one seam each, documented as a menu with
recipes and a security checklist.

```mermaid
flowchart LR
    Core["escrow core<br/>create / fill / cancel"]
    Core -->|"ICondition seam"| O["oracles/<br/>price, event, proof"]
    Core -->|"canTransfer gate"| CO["compliance/<br/>identity, jurisdiction, sanctions"]
    Core -->|"client and account layer"| W["wallet-connect/<br/>permit, Permit2, AA, passkeys"]
```

- [oracles/](oracles/): gate release on a price or event through the `ICondition` seam. [Guide](oracles/CUSTOMIZATION.md)
- [compliance/](compliance/): permission transfers through an ERC-3643-style `canTransfer` gate. [Guide](compliance/CUSTOMIZATION.md)
- [wallet-connect/](wallet-connect/): remove the two-approval friction with permit, Permit2, account abstraction, passkeys. [Guide](wallet-connect/CUSTOMIZATION.md)

## Documentation map

| To | Go to |
| --- | --- |
| See the contracts and choose a variant | [smart-contracts/](smart-contracts/), [VARIANTS.md](smart-contracts/VARIANTS.md) |
| Integrate from a client or frontend | [client/](client/) |
| Add an oracle, compliance, or wallet flow | [oracles/](oracles/CUSTOMIZATION.md), [compliance/](compliance/CUSTOMIZATION.md), [wallet-connect/](wallet-connect/CUSTOMIZATION.md) |

## Reference

- [Solidity documentation](https://docs.soliditylang.org/) (pinned compiler `0.8.36`)
- [Foundry Book](https://book.getfoundry.sh/) (upstream `v1.7.1`)
- [forge-std](https://github.com/foundry-rs/forge-std) (pinned `v1.16.2`)
