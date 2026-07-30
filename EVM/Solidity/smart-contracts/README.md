# Smart contracts (Solidity)

Contract implementations for the Solidity lab. The first artifact is an escrow, now a family of
four, each its own self-contained Foundry project.

| Folder | What it is |
| --- | --- |
| [escrow/](escrow/) | The base two-party ERC20 atomic swap: a maker escrows tokenA and names the tokenB a taker must pay. Two implementations, gas-optimized and plain, against one frozen spec. |
| [deposit-escrow/](deposit-escrow/) | A one-sided deposit-release escrow, the confirm-or-timeout pattern: a payer funds a payee against a review window. |
| [arbitrated-escrow/](arbitrated-escrow/) | A milestone escrow with neutral dispute resolution over an ERC-792 arbitrator, plus an optional ERC-3643-style compliance gate. |
| [conditional-escrow/](conditional-escrow/) | A swap whose fill is gated on an external condition, read through a provider-agnostic `ICondition` seam. Ships a reference price-threshold adapter over a Chainlink-style feed. |

Start with `escrow/`: read its `README.md`, then `SPEC.md`. The variants reuse the base escrow's
safety rules verbatim and each state plainly what they add. Further contracts are added as sibling
folders.

New to the family, or unsure which variant fits? Read [VARIANTS.md](VARIANTS.md): what each is, the
trust model behind it, the archetypes deliberately left out, and a table that picks a variant from
your situation.
