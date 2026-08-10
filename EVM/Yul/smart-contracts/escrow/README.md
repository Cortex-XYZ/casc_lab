# Escrow (Yul)

A standalone-Yul native ETH escrow. The current milestone embeds immutable agreement
terms and supports funding, buyer-authorized release, and buyer refunds at or after the
deadline.

## Current interface

- `fund()` accepts exactly the immutable amount from the buyer before the deadline.
- `release()` pays exactly the credited amount to the seller.
- `refundAfterExpiry()` pays exactly the credited amount back to the buyer.
- `status()` returns `Created` (`0`), `Funded` (`1`), `Released` (`3`), or
  `Refunded` (`4`).
- `terms()` returns buyer, seller, arbiter, amount, and deadline.

Settlement stores terminal state before transferring ETH. Rejected transfers revert the
entire operation, while forced ETH remains locked and is never included in a payout.
Dispute transitions are not implemented yet; see `SPEC.md` for the complete version-one
behavior.

## Build and test

Prerequisites are Foundry, native `solc` version 0.8.36, and Bash. From `EVM/Yul` run:

```bash
bash script/test.sh
```

The script compiles `contract/Escrow.yul` into `out/Escrow.bin` and then runs the
Solidity test harness against that raw creation bytecode. Generated `out/` and `cache/`
directories are ignored by Git.

See `TOOLING.md` for pinned compiler settings and environment-variable overrides.