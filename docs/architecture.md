# Bridgerton Architecture

## 1. Overview

Bridgerton is a lightweight, modular cross-chain messaging framework designed for simplicity, auditability, and composability. The protocol enables secure, reliable message delivery across blockchain networks through a minimal, intent-focused architecture.

**What it does:** Bridgerton allows smart contracts on one chain to send arbitrary payloads to receivers on destination chains, with guaranteed at-most-once execution semantics and acknowledged delivery via a keeper network.

**Why simplicity matters:** The smaller the auditable surface, the fewer the bugs. Bridgerton follows these design principles:

1. **KISS (Keep It Simple):** The protocol does one job—route messages idempotently across chains—and does it well. No token swaps, no rate limits, no complex governance baked into the protocol layer.

2. **Small auditable contracts:** Each Router contract fits in a reasonable code size. Core logic is ~300–400 lines: messageId generation, idempotency checks, receipt storage, and event emission. Complexity is deferred to the adapter layer.

3. **Adapter-based architecture:** All cross-chain transport is pluggable. The protocol is agnostic to the underlying bridge (Chainlink CCIP, LayerZero, Wormhole, or future protocols). Adapters are thin pipes that move bytes; they never implement business logic or message validation.

The result: A new chain integration requires only one new adapter contract, zero changes to Router, and no redeployment of existing infrastructure.

## 2. System Components

<!-- DIAGRAM: system-overview -->
```mermaid
flowchart LR
    subgraph SRC["Source chain"]
        Sender["Sender contract / EOA"] -->|"sendMessage()"| RouterA["Router (source)"]
        RouterA --> CCIPa["CCIPAdapter"]
        RouterA --> LZa["LayerZeroAdapter"]
        RouterA --> WHa["WormholeAdapter"]
    end

    CCIPa -.->|CCIP lane| CCIPb["CCIPAdapter"]
    LZa -.->|LayerZero lane| LZb["LayerZeroAdapter"]
    WHa -.->|Wormhole lane| WHb["WormholeAdapter"]

    subgraph DST["Destination chain"]
        CCIPb -->|"deliver()"| RouterB["Router (destination)"]
        LZb -->|"deliver()"| RouterB
        WHb -->|"deliver()"| RouterB
        RouterB -->|"onBridgertonMessage()"| Receiver["IBridgertonReceiver"]
    end

    Keeper["Keeper (off-chain)"] -. "observe MessageExecuted" .-> RouterB
    Keeper -. "acknowledge(receipt, sig)" .-> RouterA
```

The Bridgerton system comprises four distinct layers:

1. **User Contracts** – Applications that call `Router.sendMessage()` to initiate messages and implement `IBridgertonReceiver` to handle incoming messages.

2. **Router (On-Chain)** – One instance per chain. Owns all protocol logic: message ID generation, idempotency, receipt management, and receiver execution.

3. **Adapters (On-Chain)** – Bridge-specific relay contracts that transport the Router's byte payloads to peer routers. Extensions of `BaseAdapter`.

4. **Keeper (Off-Chain)** – Observes `MessageExecuted` events on destination chains, validates execution under per-chain finality guarantees, cryptographically signs acknowledgements, and relays ACKs back to the source Router.

## 3. Router

The Router is the sole authority over the Bridgerton protocol on each chain. It owns:

- **Message ID generation:** Deterministic, non-sequential. `messageId = keccak256(abi.encode(srcChainId, dstChainId, sender, receiver, nonce, payloadHash))`. This allows retries on different adapters without reordering.

- **Outgoing message routing:** When a user calls `sendMessage()`, the Router generates a messageId, stores a receipt, emits `MessageSent`, and calls the selected adapter's `sendMessage()` method. The adapter never validates or changes the payload—it only moves bytes.

- **Incoming message execution and idempotency:** When the adapter relays a message to the destination Router's `deliver()` function, the Router checks if the messageId has been executed before. If yes, the call reverts (idempotent). If no, the Router executes the receiver contract under try/catch, stores the result (success flag and return data hash), emits `MessageReceived` and `MessageExecuted`, and queues an acknowledgement.

- **Acknowledgement processing:** The Router accepts signed ACKs from the keeper and transitions message state from `Delivered` to `Acknowledged`. A receipt tracks all states: `None → Sent (source) / Delivered (destination) → Acknowledged (source)`.

- **Retry semantics:** If a sender's ACK timeout expires without an acknowledgement, it may call `retryMessage(message, adapter)` — re-submitting the original message struct, whose id is unchanged — through the same or a different allowed adapter. If the first attempt never landed, the retry delivers normally; if it did land, the destination Router rejects the duplicate (`AlreadyDelivered`) and the already-stored receipt remains the basis for the keeper's ACK.

**Why the Router owns all logic:** Centralizing the protocol logic in the Router ensures that every chain agrees on the same message ID scheme, execution rules, and state machine. This eliminates adapter-specific bugs and makes the system predictable.

## 4. Adapters

Adapters are the transport layer. They inherit from `BaseAdapter` and implement two critical interface points:

- **BaseAdapter shape:**
  - `router`: Immutable address of the Router that owns this adapter. All calls to `sendMessage()` must originate from the Router.
  - `sendMessage(dstChainId, encodedMessage)`: Called exclusively by the Router. The adapter never validates the payload; it only relays the encoded message bytes over its transport.
  - `remoteAdapters`: Mapping of canonical chain ids to trusted peer adapter addresses (bytes32). This prevents spoofed messages from untrusted sources.
  - Lane mapping (`setLane`): maps the canonical `chainId` to the adapter's protocol-specific lane id (CCIP chain selector, LayerZero eid, or Wormhole chain id), in both directions.

- **Why adapters stay thin:**
  - No message validation. Adapters do not inspect or reject payloads.
  - No retry or acknowledgement logic. Retries are Router-side concerns.
  - No state machine. Adapters are stateless relayers; they do not track delivery status.
  - Single responsibility: Move bytes from one chain to another, with per-adapter lane-id mapping as the sole configuration concern.

New adapters are 50–100 lines: glue code that calls a minimal hand-vendored endpoint interface, maps lane ids, and enforces router/trusted-remote checks. No redesign of the Router needed.

## 5. Message Lifecycle

### Message Statuses and State Machine

Every message progresses through a finite set of states:

- **None:** Message does not exist yet.
- **Sent:** Message initiated on the source chain. Router has emitted `MessageSent`. Awaiting transport and delivery.
- **Delivered:** Message received on the destination chain. Router has emitted `MessageReceived`. Receiver execution completed (success or revert), and result stored.
- **Acknowledged:** Source Router has received and verified a keeper-signed ACK. Message is final.

State transitions:
```
None → Sent (source Router.sendMessage)
     → Delivered (destination Router.deliver)
     → Acknowledged (source Router.acknowledge)
```

On the destination chain, once `Delivered`, a message is immutable—retries re-execute the same logic and produce the same receipt, enforcing at-most-once semantics.

### Outgoing Message

<!-- DIAGRAM: outgoing-message -->
```mermaid
sequenceDiagram
    participant Sender
    participant Router as Router (source)
    participant Adapter as IMessageAdapter
    participant Bridge as Bridge protocol

    Sender->>Router: sendMessage(dstChainId, receiver, payload, adapter)
    activate Router
    Router->>Router: require adapter allowed
    Router->>Router: nonce++, build Message, messageId = MessageLib.id(m)
    Router->>Router: status[messageId] = Sent
    Router->>Adapter: sendMessage{value: fee}(dstChainId, encode(m))
    Adapter->>Bridge: protocol-specific transport
    Router-->>Sender: messageId
    Note over Router: emit MessageSent(messageId, dstChainId, sender, receiver, adapter, nonce)
    deactivate Router
```

1. User calls `Router.send(dstChainId, receiver, payload)` on the source chain.
2. Router generates `messageId = keccak256(abi.encode(srcChainId, dstChainId, sender, receiver, nonce, keccak256(payload)))`.
3. Router stores a receipt mapping `messageId → (status: Sent, nonce, adapter, timestamp)`.
4. Router emits `MessageSent(messageId, dstChainId, sender, receiver, nonce, payload)`.
5. Router calls `selectedAdapter.send(dstChainId, receiver, abi.encode(messageId, payload))`.
6. Adapter relays the encoded message to the destination chain via its cross-chain bridge.

The nonce is per-(sender, dstChainId) pair, ensuring message ordering for each (source, destination) lane if desired. The Router increments the nonce after each send, and the messageId incorporates it, so retries on different adapters or by different senders use distinct messageIds and are treated as separate messages.

### Incoming Message

<!-- DIAGRAM: incoming-message -->
```mermaid
sequenceDiagram
    participant Bridge as Bridge protocol
    participant Adapter as Adapter (destination)
    participant Router as Router (destination)
    participant Receiver as IBridgertonReceiver

    Bridge->>Adapter: protocol callback (payload, source)
    activate Adapter
    Adapter->>Adapter: require msg.sender == endpoint
    Adapter->>Adapter: require source == trusted remote adapter
    Adapter->>Router: deliver(decode(payload))
    deactivate Adapter
    activate Router
    Router->>Router: require m.dstChainId == localChainId
    Router->>Router: id = MessageLib.id(m), require status[id] == None
    Router->>Router: status[id] = Delivered
    Note over Router: emit MessageReceived(id, srcChainId, receiver)
    alt receiver succeeds
        Router->>Receiver: onBridgertonMessage(id, srcChainId, sender, payload)
        Receiver-->>Router: returnData
        Router->>Router: receipt = (id, dstChainId, true, keccak256(returnData))
    else receiver reverts
        Router->>Receiver: onBridgertonMessage(...)
        Receiver--xRouter: revert (caught)
        Router->>Router: receipt = (id, dstChainId, false, 0x0)
    end
    Note over Router: emit MessageExecuted(id, success, returnDataHash)
    deactivate Router
```

1. Destination adapter receives relayed bytes from the cross-chain bridge and calls `Router.receive(srcChainId, adapter, messageId, sender, receiver, payload)`.
2. Destination Router checks if `messageId` already has a non-`None` status. If yes, revert (idempotent rejection).
3. Router executes the receiver: `try IBridgertonReceiver(receiver).onBridgertonMessage(messageId, srcChainId, sender, payload)`.
4. If the call succeeds, Router stores `(status: Delivered, success: true, returnDataHash: keccak256(returnData))`.
5. If the call reverts, Router catches the revert, stores `(status: Delivered, success: false, returnDataHash: 0)`, and does NOT fail the transaction.
6. Router emits `MessageReceived(messageId, srcChainId, sender, receiver, success)` and `MessageExecuted(messageId, srcChainId, sender, receiver, success, returnDataHash)`.
7. Router queues an ACK entry for the keeper to sign: `(messageId, dstChainId=this chain, success, returnDataHash)`.

A reverting receiver never causes the delivery transaction to fail. The keeper later observes `MessageExecuted`, regardless of success, and signs an ACK accordingly.

## 6. Acknowledgements

The keeper is responsible for observing message execution, validating finality, and cryptographically signing acknowledgements. Acknowledgements certify that a message was indeed delivered and executed on the destination chain.

### ACK Scheme

After execution, the keeper:

1. **Observes** the `MessageExecuted` event on the destination chain.
2. **Waits** for per-chain finality (e.g., 12 blocks deep on Ethereum, finalized tag on Proof-of-Stake chains).
3. **Re-reads** the receipt directly from the destination Router's contract state to ensure the data is immutable.
4. **Signs** an EIP-191 message: `keccak256(abi.encode(messageId, dstChainId, success, returnDataHash))`. The signature proves the keeper attests to this exact outcome.
5. **Calls** `Router.acknowledge(messageId, success, returnDataHash, signature)` on the **source** Router.

The source Router verifies the signature against the keeper's registered address, checks that the dstChainId in the message matches the original messageId's destination, and if valid, updates the receipt status to `Acknowledged`.

### Why this design

- **Cryptographic proof:** The keeper cannot forge an ACK; the signature ties it to the exact outcome.
- **Finality guarantee:** Waiting for per-chain finality ensures the keeper cannot attest to a message that might revert later.
- **Simplicity:** EIP-191 is a standard; no custom cryptography.
- **Destination never sends ACKs:** Only the keeper signs. Destination contracts never call back to the source, eliminating circular dependencies and reducing attack surface.

<!-- DIAGRAM: ack-flow -->
```mermaid
sequenceDiagram
    participant RouterB as Router (destination)
    participant Keeper
    participant RouterA as Router (source)

    Note over RouterB: emit MessageExecuted(id, success, returnDataHash)
    Keeper->>RouterB: getLogs(MessageExecuted)
    Keeper->>Keeper: enqueue Observation (dedup by messageId)
    Keeper->>Keeper: wait per-chain finality (block depth / finalized tag)
    Keeper->>RouterB: statusOf(id), receiptOf(id)  — re-read STATE
    alt state matches observation
        Keeper->>Keeper: digest = keccak256(abi.encode(id, dstChainId, success, returnDataHash))
        Keeper->>Keeper: sig = eth_sign(digest)  (EIP-191)
        Keeper->>RouterA: acknowledge(receipt, sig)
        activate RouterA
        RouterA->>RouterA: require status[id] == Sent
        RouterA->>RouterA: recover(toEthSignedMessageHash(digest), sig) == keeper
        RouterA->>RouterA: status[id] = Acknowledged, store receipt
        Note over RouterA: emit MessageAcknowledged(id, success)
        deactivate RouterA
    else reorg / mismatch
        Keeper->>Keeper: drop observation (re-observed if event persists)
    end
```

## 7. Retry

If a sender does not receive an acknowledgement within a configurable timeout, it may retry the message. Retries are flexible and transparent:

**Retry semantics:**

1. Sender calls `Router.retryMessage(messageId)` on the source chain, optionally specifying a different adapter.
2. Router checks that the original message was in `Sent` status and has not been `Acknowledged`.
3. Router emits `MessageRetried(messageId, newAdapter)` and calls the new adapter's `sendMessage()` method with the same payload.
4. Destination Router receives the relayed message and checks idempotency: the messageId already has a non-`None` status, so it reverts the `deliver()` call.
5. Destination Router does **not** re-execute the receiver. The receipt is unchanged.
6. Keeper observes the original `MessageExecuted` event (from the first delivery, not the retry), re-attests to the same outcome, and sends the ACK.

**Why this works:**

- The messageId is invariant across retries, so the destination idempotency check always recognizes retried messages.
- The adapter is swappable; a retry on a different bridge (e.g., from Chainlink to LayerZero) succeeds transparently.
- No double-execution. The receiver is protected by the idempotency check and never runs twice.
- Timeout and retry logic is the sender's responsibility; the protocol merely enforces idempotency.

<!-- DIAGRAM: retry-flow -->
```mermaid
sequenceDiagram
    participant Sender
    participant RouterA as Router (source)
    participant A1 as Adapter 1
    participant A2 as Adapter 2
    participant RouterB as Router (destination)

    Sender->>RouterA: sendMessage(..., adapter1)
    RouterA->>A1: sendMessage(dstChainId, encode(m))
    Note over A1,RouterB: transport stalls — no delivery, no ACK
    Note over Sender: ACK timeout expires (off-chain decision)
    Sender->>RouterA: retryMessage(m, adapter2)
    activate RouterA
    RouterA->>RouterA: require MessageLib.id(m) has status Sent
    RouterA->>RouterA: require m.sender == msg.sender
    RouterA->>A2: sendMessage(dstChainId, encode(m))  — SAME messageId
    Note over RouterA: emit MessageRetried(id, adapter2)
    deactivate RouterA
    A2->>RouterB: deliver(m)
    alt first attempt never landed
        RouterB->>RouterB: status None → Delivered, execute receiver
    else first attempt landed after all
        RouterB--xA2: revert AlreadyDelivered (idempotency)
    end
```

## 8. Keeper

The keeper is an off-chain service that observes destination chains, validates message execution under finality guarantees, and relays signed acknowledgements to the source chains. It is a stateless, asynchronous processor organized as a six-stage pipeline.

### Keeper Configuration

Each keeper instance is configured with a list of monitored chains. Per chain:

- `chainId`: The on-chain identifier (e.g., 1 for Ethereum mainnet, 137 for Polygon).
- `rpc`: The RPC endpoint to query and listen for events.
- `router`: The address of the Router contract on this chain.
- `finality`: A per-chain finality policy (e.g., `{ type: "blockDepth", value: 12 }` for Ethereum, `{ type: "finalized" }` for Proof-of-Stake).
- `signerPrivateKey`: The keeper's signing key (for producing EIP-191 ACKs).

### Pipeline Stages

<!-- DIAGRAM: keeper-pipeline -->
```mermaid
flowchart TD
    W["Watcher<br/><i>polls getLogs for MessageExecuted per destination chain</i>"]
    Q["Observation Queue<br/><i>in-memory FIFO, dedup by messageId</i>"]
    F["Finality Monitor<br/><i>per-chain policy: block depth or 'finalized' tag</i>"]
    V["Verifier<br/><i>re-reads statusOf/receiptOf from contract state</i>"]
    S["Signer<br/><i>EIP-191 signature over the ACK digest</i>"]
    A["Ack Sender<br/><i>acknowledge(receipt, sig) tx on the source Router</i>"]

    W -->|Observation| Q
    Q -->|final only| F
    F --> V
    V -->|"AckReceipt"| S
    V -.->|"mismatch / reorg → drop"| Q
    S -->|signature| A
    A -->|"status: Sent → Acknowledged"| DONE(["source Router updated"])
```

1. **Watcher:** Listens to the destination chain's RPC for `MessageExecuted` events emitted by the Router. Decodes the event and queues the observation: `(messageId, srcChainId, sender, receiver, success, returnDataHash, blockNumber)`. Runs continuously.

2. **Observation Queue:** A transient buffer holding raw event observations. Ensures Watcher can ingest events faster than the downstream pipeline can process them. Acts as a FIFO queue; Finality Monitor drains from here.

3. **Finality Monitor:** Polls the RPC to determine if the observed block (or finalization state) meets the chain's finality policy. For blockDepth policies, it checks `current block height - observation block height >= policy.value`. For finalized policies, it calls `eth_getBlockByNumber("finalized")`. Once finality is met, the observation transitions to the Verifier queue. Protects against short-term chain reorgs.

4. **Verifier:** Re-reads the message receipt directly from the destination Router's contract state using a synchronous RPC call. Confirms that `(success, returnDataHash)` match the observed event. If they differ, the keeper logs an anomaly and skips the message (this is a rare failure mode). If they match, the observation is passed to the Signer.

5. **Signer:** Constructs the EIP-191 message `keccak256(abi.encode(messageId, dstChainId, success, returnDataHash))`, signs it with the keeper's private key, and generates the signature. Outputs a signed ACK: `(messageId, dstChainId, success, returnDataHash, signature)`.

6. **Ack Sender:** Takes the signed ACK and calls `Router.acknowledge(...)` on the **source** chain (determined by the messageId's embedded srcChainId). Retries on transient RPC errors. Once the transaction is confirmed, the keeper's work is done.

Each stage is injection-friendly: implementations can be swapped without redesigning the pipeline. For example, in a future multi-keeper quorum scenario, the Signer stage would collect signatures from N keepers and threshold them, but the Watcher, Observation Queue, Finality Monitor, and Verifier remain unchanged.

## 9. Future Extensions

The Bridgerton protocol's minimalist design makes it extensible without requiring a redesign:

- **Multi-keeper quorum:** Today, a single keeper produces ACKs. Tomorrow, multiple keepers can independently observe and sign. The Signer stage becomes a threshold-signature collector, and the source Router verifies that a quorum (e.g., 2-of-3) of keepers attested. No changes to the Router's core logic.

- **Token transfers via ITokenAdapter:** Message payloads can encode token transfer intent. A new `ITokenAdapter` interface allows receivers to unpack and execute token moves (e.g., minting, burning, or fee deductions) deterministically. Tokens stay in the payload; the Router never touches them.

- **Routing policies:** The Router's `sendMessage()` method can be enhanced to accept a routing policy (e.g., "use the cheapest bridge," "use redundant adapters," or "failover to LayerZero if Chainlink is down"). The Router selects the adapter(s) and relays accordingly, all without changing the message format or idempotency scheme.

- **Failover and adaptive routing:** If an adapter's cross-chain bridge is congested, the keeper can trigger a retry on a different adapter and bias future sends toward the healthier bridge. The Finality Monitor and Verifier can be extended to detect stuck messages and escalate.

- **Threshold signatures:** Instead of a single keeper signature, the Signer stage can orchestrate a (k, n) threshold signature scheme. No protocol changes—just a different signature format.

In all cases, the Router's message ID generation, idempotency checks, and state machine remain constant. The protocol's "gravity" is its immutable message ID, not a centralized authority.
