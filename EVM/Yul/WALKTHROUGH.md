# Yul Escrow Funding — Local Walkthrough

This walkthrough presents the immutable-terms foundation and the first storage-backed
escrow transition.

## 1. Run the suite

From `EVM/Yul`:

```bash
bash script/test.sh
```

The script first compiles the standalone Yul source with `solc` 0.8.36, then Foundry
deploys the generated creation bytecode and runs the Solidity harness against it.

## 2. Review the agreement terms

Open `smart-contracts/escrow/contract/Escrow.yul`. The creation object reads exactly
four appended ABI words: seller, arbiter, amount, and deadline. The deploying caller is
the buyer. Invalid or noncanonical terms revert before runtime deployment.

The constructor patches all five terms into runtime bytecode with `setimmutable`.
`terms()` reads them with `loadimmutable`, so agreement terms consume no storage slots.

## 3. Review the funding transition

The runtime stores state in slot `0`:

```text
Created (0) -- fund() --> Funded (1)
```

`fund()` succeeds only when the caller is the buyer, state is `Created`, the timestamp
is before the deadline, and call value exactly equals the immutable amount. It stores
`Funded` before emitting `EscrowFunded(address indexed buyer, uint256 amount)`.

`status()` reads slot `0`. `terms()` remains read-only. Both reject ETH, and every
current function requires canonical four-byte calldata.

## 4. Review accounting and failure behavior

The contract credits `msg.value`, not its total balance. ETH forced into the escrow does
not change state, relax the exact funding requirement, or increase the credited amount.
Every rejected funding attempt reverts the value transfer and preserves both balances
and state.

The custom errors distinguish unauthorized callers, invalid state, incorrect amounts,
expired deadlines, malformed calldata, unknown selectors, and unexpected value.

## 5. Review the tests

Open `smart-contracts/escrow/tests/EscrowFoundation.t.sol`. The suite retains all
constructor, immutable-term, ABI, and fuzz coverage, then adds successful funding,
event, authorization, value boundary, deadline boundary, repeated-funding, direct ETH,
forced-ETH, and revert-safety cases.

## 6. Milestone boundary

This milestone deliberately stops at `Funded`. Release, expiry refunds, disputes,
outbound ETH transfers, failed-recipient handling, and reentrancy tests belong to the
next transition milestone.