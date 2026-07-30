# Oracle providers

Provider-specific notes for wiring an oracle into an escrow variant. The base escrow uses none
of these; see `../README.md` for why.

| Provider | Model | Use for | Folder |
| --- | --- | --- | --- |
| Chainlink | Push | Price thresholds that tolerate last-update freshness | `chainlink/` |
| Pyth | Pull | Conditions that must hold at the moment of settlement | `pyth/` |
| UMA | Optimistic | Dispute resolution and arbitrary off-chain assertions | below |

## UMA Optimistic Oracle: dispute resolution for escrows

Chainlink and Pyth answer "what is the price". An escrow more often needs "did the thing
happen": was the goods delivered, was the milestone met, who wins a dispute. That is what UMA's
Optimistic Oracle is for, and it is itself built on an escrow mechanism, which makes it the
natural bridge from this contract to an arbitrated variant.

The model is request, propose, dispute. A contract requests an answer to a question; a proposer
posts an answer with a bond; if no one disputes within a challenge window the answer is accepted
cheaply, with no vote. Only if it is disputed does it escalate to UMA's Data Verification
Mechanism, a token-holder vote. In practice roughly 1.5% of assertions are disputed, so most
resolve fast and cheap. The bond is a game-theoretic escrow: a correct asserter who is wrongly
disputed takes half the disputer's bond, and a wrong asserter loses half of theirs to the
disputer. Sources:
[UMA, how the oracle works](https://docs.uma.xyz/protocol-overview/how-does-umas-oracle-work),
[UMA blog, what is the Optimistic Oracle](https://blog.uma.xyz/articles/what-is-umas-optimistic-oracle),
both accessed 2026-07-24.

For an arbitrated escrow the attachment point is a dispute: the contract asks the Optimistic
Oracle whether the release condition is true, and settles on the answer once the challenge window
closes. The arbitrated escrow is now built, in `../../smart-contracts/arbitrated-escrow/`. It
takes any ERC-792 arbitrator, and a UMA-backed adapter is one way to supply that arbitrator,
alongside a Kleros court or a multisig.
