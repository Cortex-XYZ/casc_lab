# Yul Escrow Tooling

## Purpose

The escrow is written in standalone Yul and compiled directly with the Solidity
compiler. Foundry supplies the local EVM and Solidity-based test runner.

The tools have separate jobs:

- `solc` parses and optimizes `Escrow.yul`, then produces EVM creation bytecode.
- `forge` compiles the test harness, deploys that creation bytecode, and calls it in a
  local EVM.

## Pinned build settings

| Setting | Value | Reason |
| --- | --- | --- |
| Solidity compiler | `0.8.36` | Reproducible output and current Yul optimizer fixes. |
| Compiler mode | `--strict-assembly` | Treat the input as standalone Yul. |
| Optimizer | Enabled | Exercise the Yul optimizer used by benchmark builds. |
| Optimizer runs | `200` | Initial balanced deployment/runtime baseline. |
| EVM target | `cancun` | Broad EVM compatibility with an explicit target. |

Changing any pinned setting changes the benchmark environment and must be reviewed as
an intentional change.

## Prerequisites

- Foundry, including `forge`
- The native `solc` executable at version `0.8.36`
- Bash

Both executables must be available on `PATH`.

Confirm the installed versions:

```bash
forge --version
solc --version
```

For a compiler or Foundry binary outside `PATH`, set `YUL_SOLC` or `YUL_FORGE` to its
executable path when running the scripts.

## Build

Run from `EVM/Yul`:

```bash
bash script/build-yul.sh
```

For example:

```bash
YUL_SOLC=/path/to/solc bash script/build-yul.sh
```

The script verifies the compiler version, extracts the hexadecimal bytecode printed by
standalone assembly mode, and writes it to `out/Escrow.bin`.

## Test

Run from `EVM/Yul`:

```bash
bash script/test.sh
```

The test script first rebuilds the Yul bytecode and then runs the Foundry tests. Foundry
parses the hexadecimal text in `out/Escrow.bin` into creation bytes and deploys those
bytes. The tests do not replace the Yul implementation with a Solidity contract.

## Creation code and runtime code

A deployed EVM contract has two related programs:

1. **Creation code** validates the appended constructor words, patches the immutable
   agreement terms into a runtime copy, and returns that runtime during deployment.
2. **Runtime code** handles funding, ordinary settlement, status, and term queries.

The runtime stores only its state number in storage slot `0`. Buyer, seller, arbiter,
amount, and deadline remain embedded in deployed bytecode through Yul `setimmutable`
and `loadimmutable` operations.

## Ordinary settlement milestone

The current implementation proves that:

- standalone Yul deploys with immutable agreement terms;
- only the buyer can fund, release, or reclaim an escrow;
- release pays exactly the credited amount to the seller;
- refund becomes available at the deadline and pays exactly the credited amount to the buyer;
- terminal state is stored before an external payment, preventing authorized reentrancy;
- rejected payments revert state, balances, and events so settlement can be retried;
- forced ETH remains outside credited accounting and stays locked after settlement; and
- the Solidity harness deploys and tests the raw bytecode from `out/Escrow.bin`.

Dispute opening and arbiter resolution remain separate milestones.