# Client and frontend integration

How to drive the escrow from a client. The contract exposes four functions
(`create`, `fill`, `cancel`, `getOrder`) and three events (`OrderCreated`, `OrderFilled`,
`OrderCancelled`). Everything below is those, and the ERC20 approvals they require.

The snippets use [viem](https://viem.sh). The same flow works with ethers or any JSON-RPC
client; only the surface syntax changes.

## The flow

An escrow trade is two parties and two token approvals:

1. Maker approves the escrow to pull tokenA, then calls `create(tokenA, tokenB, amountA, amountB)`.
   `create` returns an order id.
2. Taker approves the escrow to pull tokenB, then calls `fill(id)`. tokenB goes to the maker,
   the escrowed tokenA goes to the taker.
3. Before a fill, the maker may call `cancel(id)` to recover tokenA.

```mermaid
sequenceDiagram
    actor Maker
    actor Taker
    participant Escrow
    Maker->>Escrow: approve tokenA, then create()
    Escrow-->>Maker: OrderCreated(id)
    Taker->>Escrow: approve tokenB, then fill()
    Escrow->>Maker: pays tokenB
    Escrow->>Taker: releases tokenA
```

The two approvals are the part new integrators miss: an ERC20 `transferFrom` needs a prior
`approve`, so `create` and `fill` are each two transactions unless you remove the approval step
(see `../wallet-connect/`).

## Maker: approve and create

```ts
import { createWalletClient, createPublicClient, http, parseAbi } from "viem";

const escrowAbi = parseAbi([
  "function create(address tokenA, address tokenB, uint128 amountA, uint128 amountB) returns (uint256 id)",
  "function fill(uint256 id)",
  "function cancel(uint256 id)",
  "function getOrder(uint256 id) view returns ((address maker, uint8 status, address tokenA, address tokenB, uint128 amountA, uint128 amountB))",
  "event OrderCreated(uint256 indexed id, address indexed maker, address indexed tokenA, address tokenB, uint128 amountA, uint128 amountB)",
  "event OrderFilled(uint256 indexed id, address indexed taker)",
  "event OrderCancelled(uint256 indexed id)",
]);
const erc20Abi = parseAbi([
  "function approve(address spender, uint256 amount) returns (bool)",
]);

const wallet = createWalletClient({ transport: http(RPC_URL) /* account, chain */ });
const pub = createPublicClient({ transport: http(RPC_URL) });

// 1. approve tokenA to the escrow
await wallet.writeContract({
  address: tokenA, abi: erc20Abi, functionName: "approve",
  args: [ESCROW, amountA],
});

// 2. create the order; read the id back from the receipt's OrderCreated log
const hash = await wallet.writeContract({
  address: ESCROW, abi: escrowAbi, functionName: "create",
  args: [tokenA, tokenB, amountA, amountB],
});
const receipt = await pub.waitForTransactionReceipt({ hash });
```

`create` returns the id to on-chain callers, but a client reads it from the `OrderCreated`
event in the receipt rather than from the return value, which a transaction does not surface:

```ts
import { decodeEventLog } from "viem";

const id = receipt.logs
  .map((log) => {
    try { return decodeEventLog({ abi: escrowAbi, ...log }); } catch { return null; }
  })
  .find((e) => e?.eventName === "OrderCreated")?.args.id;
```

## Taker: approve and fill

```ts
await wallet.writeContract({
  address: tokenB, abi: erc20Abi, functionName: "approve", args: [ESCROW, amountB],
});
await wallet.writeContract({
  address: ESCROW, abi: escrowAbi, functionName: "fill", args: [id],
});
```

## Reading state

`getOrder(id)` returns the full order tuple. `status` is `0 None`, `1 Open`, `2 Filled`,
`3 Cancelled`. An id that was never issued reads as a zeroed order with status `0`.

```ts
const order = await pub.readContract({
  address: ESCROW, abi: escrowAbi, functionName: "getOrder", args: [id],
});
// order.status === 1 => still open and fillable
```

One correctness note from the specification: between the status write and the token transfers
inside `fill`, `getOrder` returns `Filled` while balances are still moving. Do not treat a
`Filled` read from inside a token callback as proof the transfers settled. This is the
disclosed read-only reentrancy window in `../smart-contracts/escrow/SECURITY.md`.

## Watching events

Drive UI from the three events rather than by polling `getOrder`:

```ts
const unwatch = pub.watchContractEvent({
  address: ESCROW, abi: escrowAbi, eventName: "OrderFilled",
  onLogs: (logs) => {
    for (const l of logs) console.log("filled", l.args.id, "by", l.args.taker);
  },
});
```

`OrderCreated` is indexed by `id`, `maker`, and `tokenA`, so a client can filter for one
maker's orders or one token's orders without scanning every log. For historical orders, index
`OrderCreated` with a subgraph or a log-range query rather than reading ids one by one.
