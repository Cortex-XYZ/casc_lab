# Escrow (Yul)

A standalone-Yul native ETH escrow. The current milestone embeds immutable agreement
terms and lets the buyer move the escrow from `Created` to `Funded` by depositing the
exact agreed amount before the deadline.

## Current interface

- `fund()` accepts exactly the immutable amount from the buyer.
- `status()` returns `Created` (`0`) or `Funded` (`1`).
- `terms()` returns buyer, seller, arbiter, amount, and deadline.

Release, refund, and dispute transitions are not implemented yet. See `SPEC.md` for the
complete version-one behavior and security requirements.

## Build and test

Prerequisites are Foundry, native `solc` version 0.8.36, and Bash. From `EVM/Yul` run:

```bash
bash script/test.sh
```

The script compiles `contract/Escrow.yul` into `out/Escrow.bin` and then runs the
Solidity test harness against that raw creation bytecode. Generated `out/` and `cache/`
directories are ignored by Git.

See `TOOLING.md` for pinned compiler settings and environment-variable overrides.