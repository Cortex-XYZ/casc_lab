# Social login (OAuth2)

Social login lets a user onboard with an existing account (Google, Apple, and similar) instead
of a seed phrase. On EVM the OAuth2 identity is bound to a smart-contract account (ERC-4337),
so the login provider gates access to the account while the account holds the on-chain
authority. As with passkeys, account abstraction (ERC-4337) is the enabling layer. Sources:
[ERC-4337](https://eips.ethereum.org/EIPS/eip-4337);
[thirdweb, account abstraction in 2026](https://blog.thirdweb.com/account-abstraction-in-2026-how-eip-7702-and-erc-4337-are-transforming-ethereum-wallets-for-developers/),
accessed 2026-07-26.

For the escrow the contract is untouched. The user authenticates with the OAuth2 provider, the
resulting session authorizes signing through the smart account, and the account submits the
batched approve-and-fill user operation. The escrow sees an ordinary caller.

One thing to keep clear for any regulated deployment: the OAuth2 provider authenticates a login,
it does not perform KYC or sanctions screening. Those are separate obligations that belong to
the integrator, and the base escrow enforces neither on-chain. See `../../compliance/`.

Provider setup and the auth flow live in the client, not the contract, and are deferred to a
future front end.
