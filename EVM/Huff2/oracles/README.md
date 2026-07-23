# Oracles (Huff2)

Oracle integration patterns for Huff2 contracts.

| Folder | Pattern |
| --- | --- |
| `push/` | Oracle pushes prices/data on-chain; contracts read the latest posted value. |
| `pull/` | Contracts pull/verify a signed price update at use time. |
| `providers/` | Provider-specific integration (Pyth, Chainlink).
