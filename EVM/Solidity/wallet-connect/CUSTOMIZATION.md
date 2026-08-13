# Wallet and approval customization guide

For a library, wallet connection is not one integration, it is an extension surface. This page
documents the full menu of what a developer can customize about how a user approves tokens, signs,
holds authority, and pays for gas around the escrow, the combinations that make sense, and exactly
how a developer plugs each one in, so nobody has to change the escrow to bring their own wallet
stack.

One honesty note sets this page apart from the oracle guide. The oracle guide has one contract seam,
`ICondition`, that everything plugs into. The wallet stack has no such seam in the deployed escrow.
Almost everything here lives in the client and the user's account, above an unchanged contract. The
one place the contract could participate, accepting a signed approval, is a future specification
change and is marked as such. Reading this guide is how a developer decides what to build around the
escrow, not inside it.

Standard and provider claims are summarized from public documentation, with sources listed at the
end. Verify against the primary specs and a security review before a deployment relies on any of it.

What is on this page:

1. Two layers: what the contract requires and what the client chooses
2. The friction being removed: the two-approval flow
3. The approval menu: four ways to authorize a transfer
4. The account menu: three ways to hold authority
5. The credential menu: how a user actually signs
6. The signing-cost layer: the P256 precompile
7. The signature-plumbing layer: EIP-1271 and ERC-6492
8. The customization knobs
9. Combinations that make sense (recipes)
10. Choosing a wallet stack: a decision guide
11. How a developer plugs in
12. Security checklist
13. Sources

## 1. Two layers: what the contract requires and what the client chooses

Everything divides into two layers, and keeping them separate is the whole point.

```mermaid
flowchart TB
    subgraph Client["Client and account layer (open)"]
      B["approve / EIP-2612 / Permit2 / smart-account batch"]
      C["EOA / ERC-4337 / EIP-7702 account"]
      D["key / passkey / social login"]
    end
    subgraph Contract["Contract layer (fixed)"]
      A["escrow needs an ERC20 allowance:<br/>create pulls tokenA, fill pulls tokenB"]
    end
    Client -->|"produces the allowance the contract needs"| Contract
```

- **Contract layer (fixed today).** The escrow moves tokens with `transferFrom`, so it needs a prior
  ERC20 allowance before it can pull either side. `create` pulls tokenA and `fill` pulls tokenB,
  each through `transferFrom`, and neither reads a `permit`. This is inherent to ERC20 and true of
  the deployed, Sourcify-verified contract.
- **Client and account layer (fully open).** Which wallet, which login, whether the approval is a
  separate transaction or a signature, whether the approve and the escrow call are batched into one
  action, and whether gas is sponsored. None of this is in the contract, and all of it is a choice
  an integrator makes.

The only way the contract layer changes is a future specification amendment that has the escrow
accept a signed approval directly. That is section 11's contract-side path, and it is not built.
Everything else on this page is the client and account layer.

## 2. The friction being removed: the two-approval flow

The escrow's cost to a user is not gas, it is prompts. A first-time swap is up to four user actions:

1. `approve(escrow, amountA)` on tokenA, then
2. `create(...)`, which pulls tokenA, then, for the taker,
3. `approve(escrow, amountB)` on tokenB, then
4. `fill(id)`, which pulls tokenB.

Two of those four are approvals that exist only to satisfy ERC20. Every technique below attacks that:
it removes an approve transaction, folds it into a signature, or batches it with the call it enables,
so the maker signs once to create and the taker signs once to fill. The contract still receives an
ordinary `transferFrom` against a valid allowance either way.

## 3. The approval menu: four ways to authorize a transfer

This is the most important choice on the page, because it decides how many prompts a user sees.

| Approach | What the user does | Works for which tokens | Removes the approve tx | Needs a contract change |
| --- | --- | --- | --- | --- |
| Separate `approve` | Sends an on-chain `approve`, then the call | Every ERC20 | No | No |
| EIP-2612 `permit` | Signs an EIP-712 approval, submitted with the call | Only tokens that implement `permit` | Yes | To batch into one tx, yes |
| Permit2 | One-time `approve` to Permit2, then signs per transfer | Every ERC20 | Yes, after the one-time setup | No, if the client routes through Permit2 |
| Smart-account batch | Signs once, account runs approve then call | Every ERC20 | Batched, not removed | No |

- **Separate `approve`.** The baseline. Two transactions, two prompts, works with any token, needs
  nothing new. This is what the deployed escrow assumes today.
- **EIP-2612 `permit`.** The token itself gains a `permit(owner, spender, value, deadline, v, r, s)`
  that turns an approval into an off-chain EIP-712 signature. It is an optional ERC20 extension, so a
  token has it only if its issuer added it; USDC, DAI, USDS, and most ERC20s deployed since 2021
  implement it, but many older or minimal tokens do not. Two cautions: DAI shipped a non-standard
  variant that signs `allowed` and `expiry` instead of `value` and `deadline`, so a client must
  special-case it; and unless the escrow itself accepts the permit, the client still sends the permit
  and the escrow call as two transactions, which only a smart account or the contract-side path
  collapses into one.
- **Permit2.** Uniswap's Permit2 sidesteps the "only if the token implements permit" limit. The user
  grants a single, one-time `approve` to the canonical Permit2 contract, and from then on authorizes
  each app with an off-chain signature Permit2 verifies before it moves the tokens. It works for any
  ERC20, needs no token cooperation, and by 2026 is the default approval path for the Uniswap
  Universal Router and is integrated by aggregators including 1inch, CoW Swap, and 0x. It has two
  modes: SignatureTransfer authorizes exactly one transfer to one recipient for one amount under a
  unique nonce, and AllowanceTransfer sets a time-bounded allowance a spender can draw against. For a
  one-off escrow fill, SignatureTransfer is the closer fit.
- **Smart-account batch.** An ERC-4337 or EIP-7702 account runs "approve tokenB, then fill order N"
  as one atomic user action with one signature. The approve is not removed, it is bundled, so the
  token needs no `permit` and the escrow needs no change. This is section 4.

## 4. The account menu: three ways to hold authority

What kind of account signs decides what UX is possible above it. There are three shapes in 2026.

- **Externally owned account (EOA).** A single secp256k1 key. Cannot batch, cannot sponsor, cannot
  carry custom validation. Every approval is its own transaction. The floor.
- **ERC-4337 smart account.** Account abstraction with no consensus-layer change: the account is a
  contract with its own validation logic, driven by `UserOperation`s routed through a singleton
  `EntryPoint`. It unlocks batching, gas sponsorship through a paymaster, custom signature schemes
  (passkeys, multisig), and social recovery. EntryPoint v0.8 is the current release; it adds native
  EIP-712 user-operation hashing and native support for EIP-7702 authorizations, and it ships
  Simple7702Account, an audited minimal wallet an EOA can delegate to.
- **EIP-7702-delegated EOA.** A transaction type (`0x04`, "set code") lets an existing EOA delegate
  its execution to contract code while keeping the same address and key. The delegation persists
  across transactions until the account changes or clears it; it is not per-transaction. It is the
  migration path for the hundreds of millions of users who already have an EOA and history at it,
  where ERC-4337 targets freshly created smart accounts. It went live in Ethereum's Pectra upgrade on
  7 May 2025, and EntryPoint v0.8 lets a 7702-delegated EOA reuse the existing 4337 bundler and
  paymaster infrastructure.

For the escrow the payoff is identical across the two smart shapes: "approve tokenB and fill order N"
becomes a single signed action, and a paymaster can cover the gas so the taker holds no native token.
The contract is unchanged; it sees an ordinary caller with a valid allowance.

## 5. The credential menu: how a user actually signs

Orthogonal to the account shape is the credential the user presents. A smart account can validate any
of these, because its validation logic is code.

| Credential | What the user holds | How it reaches the contract |
| --- | --- | --- |
| Seed phrase / private key | A 12 or 24 word phrase or a raw key | Native ECDSA over secp256k1 |
| Passkey (WebAuthn) | A device credential: Face ID, Touch ID, a security key | Smart account validates a P256 signature |
| Social login (OAuth2) | An existing Google or Apple account | Provider gates a session that signs through a smart account |

- **Passkey.** A passkey signs on the secp256r1 (P256) curve, the curve W3C WebAuthn and FIDO
  hardware use, not the secp256k1 curve Ethereum uses natively. So a passkey cannot sign a raw EOA
  transaction; it works by pairing the credential with a smart account whose validation logic
  verifies a WebAuthn P256 signature. The user signs "fill order N" with Face ID, the account checks
  the P256 signature, and the escrow sees a normal call.
- **Social login.** OAuth2 authenticates a login, it does not hold on-chain authority. The session it
  issues authorizes signing through a smart account that holds the authority. Keep one line clear for
  a regulated deployment: an OAuth2 login is not KYC and not sanctions screening, which are separate
  integrator obligations the base escrow does not enforce. See `../compliance/`.

## 6. The signing-cost layer: the P256 precompile

Passkeys hinge on one piece of infrastructure: verifying a P256 signature on-chain used to be
expensive, because the EVM had no native secp256r1 operation and a Solidity verifier costs hundreds
of thousands of gas. Two specifications fix that with a precompile at address `0x100`.

- **RIP-7212** is the rollup-improvement version, deployed on several Layer 2 networks, verifying a
  P256 signature for roughly 3,450 gas, about a 100x reduction versus a Solidity verifier.
- **EIP-7951** is the mainnet version. It supersedes RIP-7212 with the same interface and the same
  `0x100` address, fixing two consensus-risk bugs in the original (a missing point-at-infinity check
  and an equality comparison that should be modular), at a revised 6,900 gas. Its status is Final.
  Because the interface and address match, a passkey account written against RIP-7212 on an L2 runs
  unchanged where EIP-7951 is present.

A passkey account should read the precompile where it exists and fall back to an audited Solidity
P256 verifier where it does not, so the same account works across chains at different gas costs. This
is the layer that makes "sign with Face ID" economical rather than a curiosity.

## 7. The signature-plumbing layer: EIP-1271 and ERC-6492

A smart account has no private key of its own, so a contract that expects a signed message needs a
way to ask the account "is this signature valid for you". Two standards carry that.

- **EIP-1271** defines `isValidSignature(bytes32 hash, bytes signature) returns (bytes4)`: a contract
  account returns a magic value when the signature is one it accepts. This is what lets a passkey
  account, a multisig, or a social-login account satisfy any off-chain-signature flow, including an
  EIP-2612 or Permit2 signature presented by a smart account rather than an EOA.
- **ERC-6492** extends validation to a counterfactual account, one whose address is known but whose
  contract is not yet deployed. The signature is wrapped with the account's deploy data; a verifier
  deploys or simulates the account, then checks EIP-1271. It matters when a user's first action is a
  signature before their account has ever been deployed on that chain.

The escrow does not call either directly, because it takes tokens by allowance, not by signature. But
any approval-by-signature path in section 3, when the signer is a smart account rather than an EOA,
resolves through EIP-1271, and ERC-6492 covers the not-yet-deployed case. A contract-side permit
path (section 11) would need to honor both to accept smart-account signatures.

## 8. The customization knobs

Inside the client and account layer these are the settings a developer chooses. Each is independent,
and a stack combines several.

- **Approval method.** Separate approve, EIP-2612 permit, Permit2 SignatureTransfer, Permit2
  AllowanceTransfer, or a smart-account batch. Section 3.
- **Approval amount.** Exact-amount versus unlimited. Exact-amount per order limits blast radius if
  the escrow or a signature is ever compromised; unlimited saves repeat prompts. Prefer exact-amount
  for an escrow, where each order's amount is known at signing time.
- **Signature deadline and nonce.** Every off-chain approval carries a deadline and a nonce. Set a
  short deadline so a leaked signature expires, and track nonces so a signature cannot replay.
- **Account shape.** EOA, ERC-4337, or EIP-7702-delegated EOA. Section 4.
- **Credential.** Seed phrase, passkey, or social login. Section 5.
- **Gas sponsorship.** Whether a paymaster covers gas, and under what policy (whitelist the escrow's
  functions, cap per-user spend, require the user to hold a specific token).
- **Batching scope.** Approve plus call, or a longer sequence (create several orders, or approve and
  fill in one action). A smart account batches an arbitrary sequence atomically.
- **P256 verification path.** Precompile where present, audited Solidity verifier as fallback.
  Section 6.
- **Counterfactual signing.** Whether the account may sign before it is deployed, which requires
  ERC-6492 on the verifying side. Section 7.

## 9. Combinations that make sense (recipes)

A knob on its own is not a design. These are combinations that fit a real escrow integration. Each
names the account, the approval, the credential, and the non-negotiable guards.

- **Lowest-friction taker fill, any token.** One signature, one prompt, works with any ERC20. An
  ERC-4337 or EIP-7702 smart account batches "Permit2 SignatureTransfer of tokenB, then `fill(id)`"
  into one user operation, with a paymaster sponsoring gas. Guards: exact-amount permit, short
  deadline, unique nonce. The best default when you control the front end.

- **Permit-native token, no account change.** The tokenB is USDC or another EIP-2612 token and you do
  not want to require a smart account. The taker signs an EIP-2612 permit for the exact amount, and
  the client submits permit and `fill` as two transactions. Removes the standalone approve, keeps an
  EOA. Guards: handle the DAI-shaped permit variant, exact amount, short deadline.

- **Passkey escrow, no seed phrase.** Onboard users with Face ID and no seed phrase. A passkey bound
  to an ERC-4337 account validates a WebAuthn P256 signature, verified through the `0x100` precompile
  where present and a Solidity fallback elsewhere. The account batches approve and fill. Guards:
  audited P256 verifier fallback, EIP-1271 signature validation, ERC-6492 if the first action
  precedes deployment.

- **Social-login escrow for non-crypto users.** Onboard with Google or Apple. OAuth2 gates a session
  that signs through a smart account holding the authority. Guards: the OAuth2 login is not KYC, so a
  regulated deployment layers compliance separately (`../compliance/`); treat the provider session as
  an authentication factor, not custody.

- **Migrate an existing EOA in place.** Your users already have funded EOAs with history and do not
  want new addresses. An EIP-7702 delegation turns each EOA into a smart account at the same address,
  reusing EntryPoint v0.8 bundlers and paymasters, so batching and sponsorship apply without a
  migration. Guards: understand the delegation persists until changed or cleared, and scope what the
  delegate contract is allowed to do.

- **Sponsored gas with a spend policy.** The taker holds tokenB but no native gas token. A paymaster
  sponsors the `fill`, restricted by policy to the escrow's functions and a per-user cap. Guards:
  whitelist function selectors, cap spend, and rate-limit to bound paymaster exposure.

## 10. Choosing a wallet stack: a decision guide

| Your constraint | Use | Account |
| --- | --- | --- |
| Any ERC20, one prompt, you own the front end | Permit2 SignatureTransfer, batched | Smart account |
| Token already implements EIP-2612, keep EOAs | EIP-2612 permit | EOA |
| No seed phrase, device-native login | Passkey over P256, EIP-1271 | Smart account |
| Non-crypto users, familiar login | Social login (OAuth2) | Smart account |
| Users already have funded EOAs | EIP-7702 delegation | Delegated EOA |
| Taker has no native gas token | Paymaster sponsorship with a policy | Smart account |
| Maximum token compatibility, minimum moving parts | Separate approve | EOA |

## 11. How a developer plugs in

Two paths, and they do not touch the same code.

**Client-side (available today, contract unchanged).** The recipe is the same for every method above:

1. Pick an account shape (EOA, ERC-4337, or EIP-7702) and a credential (key, passkey, or social).
2. Pick an approval method (approve, EIP-2612, Permit2, or a smart-account batch) and produce the
   allowance the escrow needs before `create` or `fill`.
3. For a smart account, batch the approval and the escrow call into one user operation and, if
   desired, route it through a paymaster.

The escrow receives a normal call against a valid allowance in every case. Nothing on the contract
side changes, which is why none of this is built into the deployed contract.

**Contract-side (a future specification change, not built).** The one place the contract could remove
a prompt itself is to accept a signed approval in the same call that spends it, so the maker or taker
never sends a separate approve and never needs a smart account to batch one. The shape would be a
`createWithPermit` or `fillWithPermit` that takes the EIP-2612 signature fields, calls the token's
`permit`, then proceeds exactly as `create` or `fill` do now:

```solidity
// Illustrative only. Not part of the frozen, Sourcify-verified contract.
function fillWithPermit(uint256 id, uint256 value, uint256 deadline, uint8 v, bytes32 r, bytes32 s)
    external
{
    IERC2612(orders[id].tokenB).permit(msg.sender, address(this), value, deadline, v, r, s);
    fill(id);
}
```

This is a specification amendment, logged the way skeleton-touching proposals are, not a client
choice. It only helps EIP-2612 tokens, must handle the DAI-shaped variant, and to accept
smart-account signatures would need EIP-1271 and ERC-6492 support. Permit2 and smart-account batching
already deliver the same one-signature result with no contract change, which is why this path is
documented but deferred.

## 12. Security checklist

Every signature-based approval should:

- Sign an exact amount, not unlimited, so a leaked or phished signature cannot drain more than one
  order.
- Set a short deadline and a unique nonce, so a signature expires and cannot replay.
- Expect the permit front-running griefing case: anyone can submit a broadcast permit signature
  first, consuming the nonce, so a transaction that assumes its own permit will land must tolerate an
  already-consumed permit rather than reverting. Batching the permit and the call in one atomic action
  avoids the gap.
- Present a human-readable EIP-712 message, and treat blind approval signing as the primary phishing
  vector. A user who signs a malicious permit or Permit2 message authorizes a transfer as surely as
  sending tokens.

Every smart-account or Permit2 integration should:

- Grant the one-time Permit2 approval only to the canonical Permit2 address, and re-verify that
  address per chain.
- Validate smart-account signatures through EIP-1271, and handle the not-yet-deployed case with
  ERC-6492 rather than assuming an EOA.
- For a passkey account, use an audited P256 verifier and check that the `0x100` precompile is
  actually present on the target chain before relying on it; fall back to the Solidity verifier
  otherwise.
- For an EIP-7702 delegation, scope what the delegate contract may do and understand that the
  delegation persists until changed or cleared, so a malicious or buggy delegate is not a one-block
  risk.

Every gas-sponsorship policy should:

- Whitelist the escrow's function selectors, cap per-user spend, and rate-limit, so a paymaster
  cannot be drained by unrelated traffic.

These settings separate a wallet stack that removes friction safely from one that trades a prompt for
a phishing surface. The library's job is to keep each a client-side or account-side choice, and to
keep the escrow itself out of the wallet business, moving tokens by allowance and nothing more.

## 13. Sources

- EIP-2612, permit extension for EIP-20 signed approvals:
  https://eips.ethereum.org/EIPS/eip-2612
- Uniswap Permit2 (SignatureTransfer and AllowanceTransfer):
  https://github.com/Uniswap/permit2 and https://docs.uniswap.org/contracts/permit2/overview
- ERC-4337, account abstraction using an alt mempool:
  https://eips.ethereum.org/EIPS/eip-4337
- EntryPoint v0.8 release notes (EIP-712 user-op hashes, EIP-7702 support, Simple7702Account):
  https://erc4337.substack.com/p/entrypoint-v08-released
- EIP-7702, set-code transaction:
  https://eips.ethereum.org/EIPS/eip-7702
- Ethereum Foundation, Pectra mainnet announcement:
  https://blog.ethereum.org/2025/04/23/pectra-mainnet
- RIP-7212, precompile for secp256r1 curve support:
  https://github.com/ethereum/RIPs/blob/master/RIPS/rip-7212.md
- EIP-7951, precompile for secp256r1 curve support (supersedes RIP-7212, address 0x100, 6900 gas):
  https://eips.ethereum.org/EIPS/eip-7951
- EIP-1271, standard signature validation for contracts:
  https://eips.ethereum.org/EIPS/eip-1271
- ERC-6492, signature validation for predeploy contracts:
  https://eips.ethereum.org/EIPS/eip-6492
- Safe passkeys (ERC-1271 plus WebAuthn over secp256r1, EIP-7212 precompile with a verifier fallback):
  https://docs.safe.global/advanced/passkeys/passkeys-safe
