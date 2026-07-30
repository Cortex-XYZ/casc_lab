# Escrow contract source

Two implementations of one specification (`../SPEC.md`), plus the Foundry configuration.

| File | What it is |
| --- | --- |
| `CascEscrow.sol` | The gas-optimized implementation. Packed four-slot storage, custom errors, `external` with `calldata` parameters. |
| `NaiveEscrow.sol` | A deliberately plain implementation of the same specification. One storage slot per field, string revert reasons, `public` with `memory` parameters. A style baseline, not a security baseline. |
| `foundry.toml` | The pinned toolchain configuration: solc `0.8.36`, `evm_version = cancun`, optimizer at 200 runs. |

Both files carry NatSpec on every external function, event, error, and internal helper,
explaining each state transition and each deliberate trade. Read `../SPEC.md` first; the
NatSpec references its sections.

The two implementations are behavior-frozen and are deployed to Monad testnet 10143 with source
verified on Sourcify (`../performance/`). The bit-packing in `CascEscrow` and the plain layout
in `NaiveEscrow` are the entire difference between them; the gas comparison measures exactly
that difference and nothing else.
