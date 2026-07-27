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

1. **Creation code** runs once during deployment. Its returned bytes become the code
   stored at the new contract address.
2. **Runtime code** handles every later call to that address.

`Escrow.yul` expresses both programs with Yul object notation. Its outer object copies
and returns the inner runtime object. The runtime object currently implements only the
read-only `status()` foundation needed to prove deployment, ABI dispatch, and return
encoding.

## Foundation scope

The foundation intentionally does not accept deposits or write storage yet. It proves
that:

- the standalone Yul source compiles;
- its creation code deploys successfully;
- the runtime recognizes an exact four-byte `status()` call;
- the return value uses standard 32-byte ABI encoding; and
- malformed, unknown, empty, and value-bearing calls revert.

Escrow storage and state transitions should be added only after this foundation is
reviewed.
