# Yul Escrow Ordinary Settlement — Local Walkthrough

This walkthrough presents immutable terms, exact funding, and the two undisputed
settlement paths.

## 1. Run the suite

From `EVM/Yul`:

```bash
bash script/test.sh
```

The script compiles the standalone Yul source with `solc` 0.8.36. Foundry then deploys
the generated creation bytecode and exercises it through the Solidity harness.

## 2. Review the state machine

Open `smart-contracts/escrow/contract/Escrow.yul`. The implemented state flow is:

```text
Created (0) -- fund() -----------------> Funded (1)
Funded (1)  -- release() --------------> Released (3, terminal)
Funded (1)  -- refundAfterExpiry() ----> Refunded (4, terminal)
```

The buyer can release at any time after funding. A refund is available at and after the
immutable deadline. Dispute state `2` remains reserved for the next milestone.

## 3. Review settlement safety

Both settlement paths reject ETH, require the immutable buyer, and require `Funded`.
The runtime stores terminal state before calling the recipient with exactly the immutable
amount. This ordering prevents an authorized callback from settling twice.

If the recipient rejects ETH, `TransferFailed()` reverts the entire operation. EVM
revert semantics restore `Funded`, restore balances, and discard the event so the buyer
can retry later.

## 4. Review exact accounting

Release and refund pay `amount`, never the contract's full balance. ETH forced into the
escrow remains locked after settlement and cannot produce a second payout.

Successful release emits `EscrowReleased(address indexed seller, uint256 amount)`.
Successful refund emits `EscrowRefunded(address indexed buyer, uint256 amount)`.

## 5. Review adversarial tests

Open `smart-contracts/escrow/tests/EscrowFoundation.t.sol`. Dedicated buyer and seller
actors cover rejecting recipients and authorized callback reentrancy. The suite also
covers authorization, invalid states, deadline boundaries, malformed calldata,
nonpayable calls, terminal states, forced ETH, retry behavior, event rollback, and
fuzzed settlement amounts.

## 6. Milestone boundary

This milestone deliberately excludes `openDispute()` and arbiter `resolve(bool)`.
Those transitions will reuse the verified terminal payout mechanism in the next
milestone.