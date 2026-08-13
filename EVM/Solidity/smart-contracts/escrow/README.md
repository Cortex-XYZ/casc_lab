# Escrow (Solidity)

A two-party ERC20 escrow. The maker deposits tokenA and names the tokenB amount required. A
taker pays tokenB to the maker and receives the escrowed tokenA. The maker may cancel before a
fill and recover tokenA.

One contract, one order type, three state-changing functions. Orders live in a mapping keyed
by id, so per-call cost does not grow with the number of open orders. No oracle, no arbiter,
no fees, no partial fills, no admin, no upgradeability. The contract can only ever pay out what
a maker deposited or a taker supplied, and that property is tested rather than asserted.

Two implementations are built to one specification:

- `contract/CascEscrow.sol`, the gas-optimized implementation.
- `contract/NaiveEscrow.sol`, a deliberately plain implementation of the same specification.

Both pass one shared, implementation-agnostic test suite unmodified. That is the only thing
showing they implement one specification rather than two, and it is what makes the gas
comparison in `performance/` a comparison of styles and nothing else.

Read `SPEC.md` before reading the contracts. When code and `SPEC.md` disagree, the
specification is the reference.

## State machine

```mermaid
stateDiagram-v2
    [*] --> None
    None --> Open: create()
    Open --> Filled: fill()
    Open --> Cancelled: cancel() by maker
    Filled --> [*]
    Cancelled --> [*]
```

`None` is the state of an id that was never issued. `Filled` and `Cancelled` are absorbing:
there is no path out of either.

## Layout

| Path | What is there |
| --- | --- |
| `contract/` | `CascEscrow.sol`, `NaiveEscrow.sol`, and `foundry.toml`. Heavily annotated. |
| `tests/` | The shared suite plus per-implementation harnesses, mocks, and handlers. |
| `performance/` | Gas method and the CascEscrow-versus-NaiveEscrow measured comparison. |
| `SPEC.md` | The specification the contracts are built against. |
| `SECURITY.md` | Threat model, EthTrust v3 assessment summary, and the Slither dispositions. |

## How to run it

Toolchain: Foundry, upstream `v1.7.1` (commit `4072e48705`). Install and pin it:

```
curl -L https://foundry.paradigm.xyz | bash
foundryup -i v1.7.1
```

From this `escrow/` directory:

```
forge build                                          # compile both implementations
forge test                                           # 81 tests, both implementations
forge coverage --no-match-test "test_E17" --report summary
```

`forge test` runs 81 tests: a shared suite of 76 (38 per implementation: 13 transition-table
tests, 20 named edge cases, 5 invariants) plus 5 differential tests running both
implementations on identical input. All pass.

`forge coverage` reports 100% of lines, statements, branches, and functions on both
`contract/CascEscrow.sol` and `contract/NaiveEscrow.sol`. The E17 test builds a 10,000-order
book and is excluded from coverage instrumentation for time, not for reach; it covers no line
the rest of the suite does not. See `performance/` for what the coverage number does and does
not mean.

## Security

Assessed, not audited, never certified. Assessed against the EEA EthTrust Security Levels v3,
one row per requirement, summarized in `SECURITY.md`. Slither over both implementations: every
result dispositioned, one of them a real, reproduced finding that is disclosed rather than
fixed. Read `SECURITY.md` before using anything here.

## Gas

Measured against the frozen `NaiveEscrow` baseline. Both implement one specification and pass
one shared suite unmodified, so the delta is the layout and style difference alone. On Monad
testnet chain 10143, `CascEscrow` is below `NaiveEscrow` on every entry point: `create`
-19.24%, `fill` -8.19%, `cancel` -7.23%. Method, instrument, and the full tables are in
`performance/`.

## Status

The two implementations are complete and behavior-frozen; both are deployed to Monad testnet
10143 with source verified on Sourcify. This is one implementation on one chain.

Three sibling variants build on this base and reuse the safety rules specified here:
`../deposit-escrow/` (one-sided deposit-release), `../arbitrated-escrow/` (milestone escrow with
ERC-792 dispute resolution), and `../conditional-escrow/` (a swap gated on an external condition
through an `ICondition` oracle seam). See `../VARIANTS.md` for how to choose between them. A
multi-EVM gas matrix and the integration references (`client/`, `oracles/`, `wallet-connect/`,
`compliance/`) are still to come, tracked in the parent folder.
