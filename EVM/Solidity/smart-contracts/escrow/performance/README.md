# Performance

Gas measured against a frozen baseline, and coverage reported as a real number. Every figure
here is either a transaction-receipt reading or a `forge coverage` result. Nothing is asserted
as an adjective.

## Method

The optimization claim is a measured delta against a named baseline, never a standalone
adjective. `CascEscrow` is the optimized implementation; `NaiveEscrow` is a deliberately plain
implementation of the same specification (SPEC section 8). Both pass one shared test suite
unmodified, so the gap between them is the layout and style difference and nothing else.

Gas is read from transaction-receipt `gasUsed`, measured against the Monad testnet gas
schedule. The receipt is the behavior; a local gas estimate is not, and the two are reported
separately below where they differ. Monad prices cold storage and account access higher than
Ethereum (cold storage access 8,100 gas against 2,100;
https://docs.monad.xyz/developer-essentials/opcode-pricing, accessed 2026-07-23), so these are
Monad-schedule figures and are labeled as such. A multi-EVM matrix that measures the same
sequence under other schedules is future work.

**Why receipts and not `forge`.** Measured finding: under the Monad Foundry fork
(`v1.7.1-monad-v1.0.0`), `forge test` and `forge snapshot` report Ethereum-schedule gas, not
Monad-schedule gas. A cold storage read comes back at the Ethereum 2,100 rather than the Monad
8,100 under every switch tried. So a `forge` gas figure published as a Monad number would be
wrong by the schedule difference. Every Monad figure in this document is therefore read from an
`anvil --monad` transaction receipt, and the instrument was validated before it was trusted by
reproducing the documented Monad cold-access surcharge on the same binary (a cold storage read
differenced at 8,263 gas, matching the 8,100 surcharge plus a warm access). This is a property
of the measurement tool, stated so no reader mistakes a `forge` gas report here for a Monad
number.

Each figure is one named success path per entry point, with a fresh maker and taker per
implementation. Sharing actors between the two implementations would make whichever is measured
second look cheaper on `fill` by roughly 17,100 gas, for a reason unrelated to the contract
(the taker's tokenB balance going zero-to-nonzero once and nonzero-to-nonzero once). Separate
actors remove that confound.

## Result: CascEscrow against NaiveEscrow, Monad testnet chain 10143

Measured 2026-07-21, receipt `gasUsed`, chain id read back from the endpoint before and after
the run.

| Entry point | CascEscrow | NaiveEscrow | Delta | Delta % |
| --- | ---: | ---: | ---: | ---: |
| `create` | **236,242** | 292,539 | -56,297 | **-19.24%** |
| `fill` | **178,252** | 194,157 | -15,905 | **-8.19%** |
| `cancel` | **103,783** | 111,869 | -8,086 | **-7.23%** |

`CascEscrow` is strictly below `NaiveEscrow` on every entry point, so the optimization claim is
earned on every path rather than on an average.

### Where the `create` saving comes from, measured

`create` writes four storage slots in `CascEscrow` and six in `NaiveEscrow`: two fewer cold
zero-to-nonzero `SSTORE`s. One cold `SSTORE` on Monad was measured by differencing adjacent
write probes at 28,159 and 28,092 gas. Two of them is roughly 56,200; the measured `create`
saving is 56,297 on chain. The small remainder is the bit-packing arithmetic `CascEscrow` pays
that `NaiveEscrow` does not. This matches the documented decomposition: `SSTORE_SET_GAS` is
20,000 (https://eips.ethereum.org/EIPS/eip-2200, accessed 2026-07-23) plus Monad's 8,100 cold
surcharge, predicting 28,100 per cold `SSTORE`.

`cancel`'s saving is consistent with the single cold read `CascEscrow` avoids by never touching
tokenB's slot, which a cancel does not need. `fill`'s saving is measured but not yet attributed
to specific opcodes; no attribution is invented here.

## Two honest caveats

**Local and on-chain gas are not identical.** The same sequence run on a local Monad simulator
returns figures 991 to 3,462 gas below chain 10143, a 0.92% to 1.46% gap per entry point. The
gap reproduced byte-identically across two independent RPC providers (QuickNode and the Monad
Foundation endpoint), so it is a property of the chain against the local simulator, not
endpoint noise. It has not been reconciled and is recorded as an open item rather than
explained away. The percentage deltas above are unaffected: both contracts run under the
identical instrument, so their relative difference holds.

**Cross-run `create` figures need a calldata correction.** `create` takes two token addresses
in calldata, and calldata costs 4 gas per zero byte against 16 per non-zero. A fresh token
deployment draws a fresh address with a different zero-byte count, moving the number for a
reason unrelated to the code. Measured: two runs differed by exactly the 12 gas the address
zero-byte counts predicted. `fill(id)` and `cancel(id)` take only a fixed order id, so they are
byte-identical across runs and need no correction; both returned identical figures across the
two providers.

## Against production swaps, and what our gas buys

The Casc-against-Naive numbers above are a style comparison, not a claim that this escrow is cheap
in absolute terms. Measured against a production OTC swap it is not, and the reason is
architectural rather than an optimization gap, so it is stated plainly here.

Under one instrument (the same solc 0.8.36 / cancun / optimizer-200, the same `MockERC20` tokens,
cold state, Ethereum gas schedule, execution gas excluding the 21,000 intrinsic), our full
lifecycle `create` then `fill` costs about 206,300 gas across two transactions. AirSwap's
`swapLight`, the gas path of an audited production swap, settles the same two-party trade for
about 95,400 in one transaction. We are roughly 2.2 times more expensive, plus a second intrinsic
cost.

That gap is the price of two properties `swapLight` does not provide. `swapLight` keeps the order
off-chain as a signed message and moves both legs directly with no custody. This escrow stores the
order on-chain (`create` writes four slots) and holds tokenA in custody until `fill` or `cancel`,
so an order is readable by anyone through `getOrder` and settlement does not depend on the maker
keeping an approval and balance. On a pure spot swap that on-chain-order and custody model is not
worth its gas; on a conditional, milestone, or arbitrated escrow, which needs on-chain state
regardless, it is. The value of this work is that model and the verification rigor around it, not
a low gas number. 1inch LOP v4 is the same off-chain-order, no-custody class as `swapLight`; a
first-party measurement of it is a research open item.

## Deployed and verified

Source verified on Sourcify, `exact_match` (the metadata hash in the deployed bytecode matches
the compiled source, not merely the runtime code). Sourcify records solc `0.8.36`, `evmVersion`
`cancun`, optimizer on at 200 runs, which is the SPEC section 11 toolchain pin attested by a
third party against on-chain bytecode.

| Contract | Chain 10143 address |
| --- | --- |
| `CascEscrow` | `0xe36cc886Aff76bb21f3D98FC1c158A66CcC63f1d` |
| `NaiveEscrow` | `0xAd4c8cBDb2834AEcCea4Bc6d95D0A9a0e072E097` |

## Coverage

`forge coverage --no-match-test "test_E17" --report summary`, both implementations at 100%:

| File | Lines | Statements | Branches | Funcs |
| --- | --- | --- | --- | --- |
| `contract/CascEscrow.sol` | 100% (41/41) | 100% (51/51) | 100% (9/9) | 100% (7/7) |
| `contract/NaiveEscrow.sol` | 100% (48/48) | 100% (44/44) | 100% (17/17) | 100% (7/7) |

The repository-wide average is lower, around 90%, because adversarial mocks and test
scaffolding declare behavior the suite selects between (a fee token used at 1% and at 100%
never exercises the intermediate branch). Those are unexercised branches of tools, not of the
artifact. The two figures are reported separately rather than blended into a flattering single
number. E17 is excluded from instrumentation because its 10,000-order book does not finish in a
usable time under coverage; it covers no line the rest of the suite does not, so excluding it
cannot move the numbers above.

### What the coverage number does not mean

100% branch coverage says every branch executed. It does not say any assertion would have
failed had the branch behaved differently. A worked example from this same code: `create` is at
100% on both implementations, and `SECURITY.md` records a reproduced reentrancy finding in
`create` that the suite does not catch. Full coverage and an uncaught defect in the same
function. Coverage is a floor under the suite, not a statement about it. The stronger evidence
is elsewhere: a differential test running both implementations on identical input, and mutation
testing (eleven mutants, all killed). See `tests/SUITE_STRENGTH.md`.
