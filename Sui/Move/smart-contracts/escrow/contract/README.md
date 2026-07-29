# Escrow Contract Source (Sui Move)

This directory contains the Sui Move smart contracts implementing asset locking, single-owner custodied swaps, and peer-to-peer shared object exchanges.

The package is modularly structured into three core modules:
1. **`lock`**: Low-level asset locking primitive using dynamic object fields (`Locked<T>` and `Key`).
2. **`owned`**: Custodied / single-owner escrow pattern managed by a trusted third party.
3. **`shared`**: Peer-to-peer trustless escrow pattern built on Sui shared objects.

---

## Architecture Overview

```mermaid
flowchart TD
    SubA["Asset A (key + store)"] -->|"lock::lock"| LockedA["Locked(T) + Key A"]
    SubB["Asset B (key + store)"] -->|"lock::lock"| LockedB["Locked(U) + Key B"]

    subgraph EscrowModels ["Escrow Models"]
        direction TB
        LockedA -->|"Option 1: owned::create"| Custody["Owned Escrow (Custodian)"]
        LockedB -->|"Option 1: owned::create"| Custody
        
        LockedA -->|"Option 2: shared::create"| SharedObj["Shared Object Escrow (P2P)"]
    end

    Custody -->|"owned::swap"| Exchange1["Atomic Swap via Custodian"]
    SharedObj -->|"shared::swap"| Exchange2["Atomic Direct P2P Swap"]
```

---

## 1. Asset Lock Primitive (`lock.move`)

Before an asset can be placed in escrow, it is locked using `lock::lock`. This attaches the asset to a `Locked<T>` container via **Dynamic Object Fields (DOF)** and produces a matching `Key`.

### Sequence Diagram: Lock & Unlock

```mermaid
sequenceDiagram
    autonumber
    actor Alice
    participant LockModule as "lock::lock"
    participant LockedObj as "Locked Container"
    participant KeyObj as "Key Object"

    Alice->>LockModule: lock(item, ctx)
    LockModule->>LockedObj: Create container & attach item via DOF
    LockModule->>KeyObj: Mint Key (for: object::id(&key))
    LockModule-->>Alice: Return (Locked, Key)
    
    Note over Alice, KeyObj: Key ID must match locked.key
    Alice->>LockModule: unlock(locked, key)
    LockModule->>Alice: Extract item & destroy Locked container
```

### Actual Code Snippet (`lock.move`)

```move
/// Lock an object into a `Locked` container and receive a `Key`.
public fun lock<T: key + store>(obj: T, ctx: &mut TxContext): (Locked<T>, Key) {
    let key = Key { id: object::new(ctx) };
    let mut lock = Locked {
        id: object::new(ctx),
        key: object::id(&key),
    };

    // Attach object via Dynamic Object Field (DOF)
    dof::add(&mut lock.id, LockedObjectKey {}, obj);

    (lock, key)
}
```

---

## 2. Custodied / Single-Owner Escrow (`owned.move`)

In the single-owner model, both parties lock their assets and transfer their `Escrow` objects to a designated **Custodian** (trusted third-party). The custodian executes `owned::swap` to complete the trade.

### Sequence Diagram: Custodied Swap Flow

```mermaid
sequenceDiagram
    autonumber
    actor Alice
    actor Bob
    actor Custodian
    participant OwnedModule as "owned::swap"

    Alice->>Custodian: create escrow (Escrow A for Bob's Key B)
    Bob->>Custodian: create escrow (Escrow B for Alice's Key A)
    
    Custodian->>OwnedModule: swap(Escrow A, Escrow B)
    Note over OwnedModule: Verify senders, recipients & exchange keys match
    OwnedModule->>Bob: Transfer Asset A
    OwnedModule->>Alice: Transfer Asset B
```

### Actual Code Snippet (`owned.move`)

```move
/// Function for custodian (trusted third-party) to perform a swap between two parties.
public fun swap<T: key + store, U: key + store>(obj1: Escrow<T>, obj2: Escrow<U>) {
    let Escrow {
        id: id1,
        sender: sender1,
        recipient: recipient1,
        exchange_key: exchange_key1,
        escrowed_key: escrowed_key1,
        escrowed: escrowed1,
    } = obj1;

    let Escrow {
        id: id2,
        sender: sender2,
        recipient: recipient2,
        exchange_key: exchange_key2,
        escrowed_key: escrowed_key2,
        escrowed: escrowed2,
    } = obj2;

    // Validate reciprocity
    assert!(recipient1 == sender2, EMismatchedSenderRecipient);
    assert!(recipient2 == sender1, EMismatchedSenderRecipient);
    assert!(exchange_key1 == escrowed_key2, EMismatchedExchangeObject);
    assert!(exchange_key2 == escrowed_key1, EMismatchedExchangeObject);

    // Atomic execution & object deletion (claims storage rebates)
    id1.delete();
    id2.delete();

    transfer::public_transfer(escrowed1, recipient1);
    transfer::public_transfer(escrowed2, recipient2);
}
```

---

## 3. Shared Object Peer-to-Peer Escrow (`shared.move`)

In the P2P shared object model, Alice creates a shared `Escrow` object onchain. Anyone can view the offer, but **only the designated recipient with the matching `Locked<U>` + `Key`** can execute `shared::swap`.

### Sequence Diagram: Direct P2P Swap

```mermaid
sequenceDiagram
    autonumber
    actor Alice
    actor Bob
    participant SharedEscrow as "Shared Escrow Object"
    participant SharedModule as "shared::swap"

    Alice->>SharedEscrow: shared::create(Locked A, Key A, recipient: Bob, exchange_key: Key B)
    Note over SharedEscrow: Escrow object is shared onchain
    
    Bob->>SharedModule: swap(Escrow, Key B, Locked B, ctx)
    Note over SharedModule: Verify Bob is recipient & Key B matches exchange_key
    SharedModule->>Bob: Return Escrowed Asset A
    SharedModule->>Alice: Transfer Bob's Asset B (unlocks Locked B with Key B)
    SharedModule->>SharedEscrow: Delete Escrow Object & Claim Storage Rebate
```

### Actual Code Snippet (`shared.move`)

```move
/// Recipient swaps their Locked asset for the shared escrowed item.
public fun swap<T: key + store, U: key + store>(
    mut escrow: Escrow<T>,
    key: Key,
    locked: Locked<U>,
    ctx: &mut TxContext,
): T {
    // 1. Remove escrowed item from Dynamic Object Field
    let escrowed = dof::remove<EscrowedObjectKey, T>(&mut escrow.id, EscrowedObjectKey {});

    let Escrow {
        id,
        sender,
        recipient,
        exchange_key,
    } = escrow;

    // 2. Enforce access control and key matching
    assert!(recipient == ctx.sender(), EMismatchedSenderRecipient);
    assert!(exchange_key == object::id(&key), EMismatchedExchangeObject);

    // 3. Unlock and transfer recipient's asset to sender
    transfer::public_transfer(locked.unlock(key), sender);

    // 4. Emit event and delete Escrow ID (storage gas refund)
    event::emit(EscrowSwapped { escrow_id: id.to_inner() });
    id.delete();

    // 5. Return escrowed item to recipient
    escrowed
}
```

---

## Localnet Setup & Package Deployment Guide

Follow these step-by-step instructions to set up a local network node, fund your local wallet, build/test, and publish the Move escrow package.

### Step 1: Start Sui Localnet
In your first terminal window, start a clean local validator node:

```bash
sui start --with-faucet --force-regenesis
```
*Leave this terminal window running as your local network server.*

### Step 2: Switch CLI Environment & Fund Address
In a **second terminal window**:

```bash
# 1. Switch active environment to local
sui client switch --env local

# 2. Get local SUI gas tokens from the faucet
sui client faucet

# 3. Check your active wallet balance
sui client balance
```

### Step 3: Build & Test Move Package
Navigate to the contract package directory:

```bash
cd Sui/Move/smart-contracts/escrow/contract

# Build package with strict linter checks
sui move build --lint --warnings-are-errors

# Run unit test suite (13 passing tests)
sui move test
```

### Step 4: Publish Package to Localnet
Deploy the package to your running local node:

```bash
sui client publish
```

Sui CLI automatically deploys `lock`, `owned`, and `shared` modules, creates your `UpgradeCap`, and records the deployment details in `Published.toml`.

### Step 5: Inspect Deployed Package & Interact
```bash
# Query the published package details on localnet
sui client object <PACKAGE_ID>

# Query your Upgrade Capability
sui client object <UPGRADE_CAP_ID>
```

---

## How Each Piece Comes Together

1. **Locking Mechanism**: The `lock` module decouples an asset's storage footprint from its trade rights by issuing a `Key`. The asset remains safe in `Locked<T>` until the `Key` is presented (`locked.key == object::id(&key)`).
2. **Flexible Execution Models**:
   - **Custodian Flow (`owned.move`)**: Best for structured/brokered trades where a trusted entity verifies offchain conditions before executing swaps atomically.
   - **Direct P2P Flow (`shared.move`)**: Completely trustless onchain exchange without intermediaries.
3. **Storage Gas Optimization**: Unpacking structs (`let Escrow { id, ... } = escrow;`) and calling `id.delete()` destroys the object's UID, **reclaiming storage rebates** on Sui and providing net negative storage gas costs upon swap completion.
