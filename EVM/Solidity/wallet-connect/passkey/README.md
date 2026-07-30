# Passkey (WebAuthn)

A passkey lets a user sign with a device credential (Face ID, Touch ID, a security key) instead
of a seed phrase. On EVM this works by pairing the passkey with a smart-contract account
(ERC-4337): the account's validation logic verifies a WebAuthn signature rather than a single
ECDSA key. Account abstraction is what makes passkey login possible: ERC-4337 lets an account
carry custom signature-validation logic. Sources:
[ERC-4337](https://eips.ethereum.org/EIPS/eip-4337);
[thirdweb, account abstraction in 2026](https://blog.thirdweb.com/account-abstraction-in-2026-how-eip-7702-and-erc-4337-are-transforming-ethereum-wallets-for-developers/),
accessed 2026-07-26.

For the escrow this changes nothing in the contract. The taker signs "approve tokenB and fill
order N" with a passkey, the smart account validates the WebAuthn signature, and the batched
user operation reaches `fill` exactly as a normal transaction would. The escrow sees an ordinary
caller.

Registration and authentication follow the standard WebAuthn ceremony (create a credential
bound to the account, then assert it to sign). The implementation lives in the account and the
client, not in the escrow, and is deferred to a future front end. This page marks where it
attaches: at the wallet, above an unchanged contract.
