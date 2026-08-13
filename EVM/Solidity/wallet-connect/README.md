# Wallet connect

Why this folder exists for an escrow: the escrow's two-approval flow is the exact UX problem
account abstraction solves. `create` needs a prior `approve` of tokenA, and `fill` needs a
prior `approve` of tokenB, so each is two transactions and two wallet prompts. Everything here
is about removing that friction and about how a user signs at all (passkeys, social login).

```mermaid
flowchart LR
    subgraph Default["Default: up to four prompts"]
      direction LR
      A1["approve tokenA"] --> A2["create()"] --> A3["approve tokenB"] --> A4["fill()"]
    end
    subgraph Improved["With permit, Permit2, or a smart account"]
      direction LR
      B1["one signature"] --> B2["settle"]
    end
```

What is contract-side and what is client-side, stated plainly:

- **Contract-side:** the escrow requires an ERC20 allowance before it can `transferFrom`. That
  is inherent to ERC20 and true of the deployed contract today. Whether the escrow itself
  accepts an EIP-2612 `permit` (a signed approval passed into the call) is a possible future
  specification change; the current contract does not, so approvals are separate calls.
- **Client-side:** which wallet, which login method, whether gas is sponsored, and whether the
  approve and the call are batched into one user action. None of this is in the contract.

## Removing the extra approve: EIP-2612 permit

EIP-2612 adds a `permit(address owner, address spender, uint value, uint deadline, uint8 v,
bytes32 r, bytes32 s)` function to an ERC20: the holder signs an approval as an off-chain
EIP-712 message, and that signature is submitted on-chain instead of a separate `approve`
transaction. The approval can then be sponsored or batched, removing the standalone approve tx.
`permit` is an optional extension, so a token has it only if its issuer added it. Source:
[EIP-2612](https://eips.ethereum.org/EIPS/eip-2612), accessed 2026-07-26.

Two limits to be honest about: it only helps for tokens that implement `permit` (not all
ERC20s do), and unless the escrow itself accepts the permit, the client still sends the permit
and the escrow call as two transactions. Batching them into one is what account abstraction
adds.

## Signing and batching: account abstraction

- **ERC-4337** defines account abstraction with no consensus-layer change: a user's account can
  be a smart contract with its own validation logic, used instead of an externally owned
  account, with `UserOperation`s routed through a singleton `EntryPoint`. That enables passkey
  login, gas sponsorship through a paymaster, social recovery, and batching several actions
  (approve tokenB, then `fill`) into one user operation. Sources:
  [ERC-4337](https://eips.ethereum.org/EIPS/eip-4337);
  [thirdweb, account abstraction in 2026](https://blog.thirdweb.com/account-abstraction-in-2026-how-eip-7702-and-erc-4337-are-transforming-ethereum-wallets-for-developers/),
  accessed 2026-07-26.
- **EIP-7702** adds a transaction type (`0x04`, "set code") that lets an existing externally
  owned account delegate its execution to contract code while keeping the same address. The
  delegation persists across transactions until the account changes or clears it; it is not
  per-transaction. It is the migration path for users who already have history at an EOA, where
  ERC-4337 targets new smart accounts. EIP-7702 went live in Ethereum's Pectra upgrade on 7 May
  2025. Sources: [EIP-7702](https://eips.ethereum.org/EIPS/eip-7702);
  [Ethereum Foundation, Pectra mainnet announcement](https://blog.ethereum.org/2025/04/23/pectra-mainnet),
  accessed 2026-07-26.

For the escrow, the payoff is concrete: with a smart account, "approve tokenB and fill order N"
becomes a single batched user operation with one signature, and a paymaster can sponsor the
gas so the taker needs no native token. The escrow contract is unchanged; the improvement is
entirely in how the client assembles and submits the calls.

See `passkey/` for WebAuthn-based signing and `social-login-oauth2/` for social login, both of
which are login methods that ride on a smart-contract account.

## Full menu: the customization guide

This README covers the two headline techniques. For the complete menu, the four approval methods
(separate approve, EIP-2612, Permit2, smart-account batch), the three account shapes, the credential
and P256 precompile layers, the recipes, the decision guide, and the security checklist, see
[CUSTOMIZATION.md](CUSTOMIZATION.md).

## Deferred, not built

No client, wallet, or account-abstraction code is built in this iteration. This is reference
for integrators and the specified home for a future front end.
