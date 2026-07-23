# Oracles (Pinocchio)

Oracle integration patterns for Pinocchio contracts.

| Folder | Pattern |
| --- | --- |
| `push/` | Oracle pushes prices/data on-chain; contracts read the latest posted value. |
| `pull/` | Contracts pull/verify a signed price update at use time. |
| `providers/` | Provider-specific integration (Pyth, Chainlink).
