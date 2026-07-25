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
        CCIPb -->|"deliver() = 1 vote"| RouterB["Router (destination)"]
        LZb -->|"deliver() = 1 vote"| RouterB
        WHb -->|"deliver() = 1 vote"| RouterB
        RouterB -->|"executes once at quorum"| Receiver["IBridgertonReceiver"]
    end

    Keepers["Keepers (off-chain, M-of-N)"] -. "observe MessageExecuted" .-> RouterB
    Keepers -. "acknowledge(receipt, sigs[])" .-> RouterA
    Keepers -. "retryMessage() on stall" .-> RouterA
```

The Bridgerton system comprises four distinct layers:

1. **User Contracts** – Applications that call `Router.sendMessage()` to initiate messages and implement `IBridgertonReceiver` to handle incoming messages.

2. **Router (On-Chain)** – One instance per chain. Owns all protocol logic: message ID generation, delivery-quorum vote counting, idempotency, receipt management, receiver execution, and M-of-N keeper signature verification.

3. **Adapters (On-Chain)** – Bridge-specific relay contracts that transport the Router's byte payloads to peer routers. Extensions of `BaseAdapter`.

4. **Keepers (Off-Chain)** – Observe `MessageExecuted` events on destination chains, validate execution under per-chain finality guarantees, cryptographically co-sign acknowledgements (one aggregator collects the M-of-N quorum from follower keepers), relay ACKs back to the source Router, and automatically retry stalled deliveries through alternate adapters.

## 3. Router

The Router is the sole authority over the Bridgerton protocol on each chain. It owns:

- **Message ID generation:** Deterministic, non-sequential. `messageId = keccak256(abi.encode(srcChainId, dstChainId, sender, receiver, nonce, quorum, payloadHash))`. The delivery quorum threshold is hashed into the id, so a relaying adapter that tampers with the threshold (or any other field) produces a different id that never accumulates honest votes. Retries on different adapters reuse the same id.

- **Outgoing message routing:** When a user calls `sendMessage()`, the Router generates a messageId, marks it `Sent`, emits `MessageSent` (once per adapter) plus `MessageDispatched` (once, carrying the full encoded message for off-chain reconstruction), and calls each selected adapter's `sendMessage()` method with its explicit fee (`sum(fees) == msg.value`). The adapter never validates or changes the payload—it only moves bytes. The single-adapter overload is an implicit 1-of-1 quorum.

- **Incoming vote counting and idempotency:** When an allowed adapter relays a message to the destination Router's `deliver()` function, the Router records one vote for that (messageId, adapter) pair — a repeated delivery from the same adapter reverts `AlreadyDelivered` — and emits `MessageDeliveryProgress`. Below the message's quorum threshold nothing else happens. At exactly the threshold, the Router executes the receiver contract under try/catch, stores the result (success flag and return data hash), and emits `MessageReceived` and `MessageExecuted`. Votes arriving after execution are counted silently (never reverted, so redundant bridge lanes are not poisoned). The owner-set `minQuorum` floor rejects inbound messages whose threshold is below the chain's policy.

- **Acknowledgement processing:** The Router accepts `acknowledge(receipt, signatures)` with exactly `ackThreshold` keeper signatures ordered by strictly ascending signer address (which enforces uniqueness), each of which must recover to a member of the owner-managed keeper set. Valid quorums transition message state `Sent → Acknowledged`.

- **Retry semantics:** `retryMessage(message, adapter)` is permissionless: it only re-transmits a message struct whose id is already registered as `Sent` on this Router, at the caller's expense. If the original attempt never landed, the retry delivers a fresh vote; if it did land, the destination rejects the duplicate vote from a same adapter and counts a new adapter's vote toward the quorum. This is the primitive the keeper uses for automatic failover.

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

- **None:** Message does not exist yet. On the destination chain a message also remains `None` while delivery votes accumulate below its quorum threshold — progress is visible via `deliveryCountOf(messageId)` and `MessageDeliveryProgress` events, not a status change.
- **Sent:** Message initiated on the source chain. Router has emitted `MessageSent` per adapter and `MessageDispatched` once. Awaiting transport and delivery quorum.
- **Delivered:** Delivery quorum reached on the destination chain. Router has emitted `MessageReceived`, executed the receiver exactly once (success or revert), and stored the result.
- **Acknowledged:** Source Router has received and verified an M-of-N keeper-signed ACK. Message is final.

State transitions:
```
None → Sent (source Router.sendMessage)
     → Delivered (destination Router.deliver — the vote that reaches the quorum threshold)
     → Acknowledged (source Router.acknowledge with ackThreshold keeper signatures)
```

On the destination chain, once `Delivered`, a message is immutable — late votes are recorded but never re-execute the receiver, enforcing at-most-once semantics.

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

1. User calls `Router.sendMessage(dstChainId, receiver, payload, adapter)` (1-of-1) or `Router.sendMessage(dstChainId, receiver, payload, adapters[], threshold, fees[])` on the source chain.
2. Router generates `messageId = keccak256(abi.encode(srcChainId, dstChainId, sender, receiver, nonce, quorum, keccak256(payload)))`.
3. Router marks `messageId → status: Sent`.
4. Router emits `MessageSent(messageId, ...)` once per adapter (same id) and `MessageDispatched(messageId, quorum, encodedMessage)` once.
5. Router calls each `adapter.sendMessage{value: fees[i]}(dstChainId, encodedMessage)` — the identical bytes go down every lane.
6. Each adapter relays the encoded message to the destination chain via its cross-chain bridge.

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
    Router->>Router: require m.dstChainId == localChainId, m.quorum >= minQuorum
    Router->>Router: id = MessageLib.id(m), require !hasDelivered[id][adapter]
    Router->>Router: count = ++deliveryCount[id]
    Note over Router: emit MessageDeliveryProgress(id, adapter, count, m.quorum)
    alt count < m.quorum
        Router->>Router: return — no execution yet
    else quorum reached (status still None)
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
        Note over Router: emit MessageExecuted(id, srcChainId, success, returnDataHash)
    end
    deactivate Router
```

1. Destination adapter receives relayed bytes from the cross-chain bridge and calls `Router.deliver(message)`.
2. Destination Router verifies the adapter is allowed, the message targets this chain, and its quorum meets the `minQuorum` floor.
3. Router records one delivery vote for this adapter. The same adapter delivering the same messageId twice reverts (`AlreadyDelivered`); distinct allowed adapters each contribute exactly one vote. `MessageDeliveryProgress(id, adapter, count, threshold)` is emitted per vote.
4. Below the quorum threshold the call returns — the receiver does not run. Votes arriving after execution are also accepted silently.
5. At exactly the threshold, Router executes the receiver once: `try IBridgertonReceiver(receiver).onBridgertonMessage(messageId, srcChainId, sender, payload)`.
6. On success, Router stores `(status: Delivered, success: true, returnDataHash: keccak256(returnData))`; on revert it catches, stores `(status: Delivered, success: false, returnDataHash: 0)`, and does NOT fail the transaction.
7. Router emits `MessageReceived(messageId, srcChainId, receiver)` and `MessageExecuted(messageId, srcChainId, success, returnDataHash)`.

A reverting receiver never causes the delivery transaction to fail. The keepers later observe `MessageExecuted`, regardless of success, and sign an ACK accordingly.

## 6. Acknowledgements

Keepers are responsible for observing message execution, validating finality, and cryptographically co-signing acknowledgements. Acknowledgements certify that a message was indeed delivered and executed on the destination chain.

### ACK Scheme

After execution, each keeper independently:

1. **Observes** the `MessageExecuted` event on the destination chain (the event carries `srcChainId`, so no chain-pairing configuration is needed).
2. **Waits** for per-chain finality (e.g., 12 blocks deep on Ethereum, finalized tag on Proof-of-Stake chains).
3. **Re-reads** the receipt directly from the destination Router's contract state to ensure the data is immutable.
4. **Signs** an EIP-191 message: `keccak256(abi.encode(messageId, dstChainId, success, returnDataHash))`. The signature proves the keeper attests to this exact outcome.

Followers then POST their signatures to the aggregator keeper, which verifies each one against the configured keeper set, buckets by digest (keepers that disagree about the outcome never mix), and — once `ackThreshold` distinct signatures exist — **calls** `Router.acknowledge(receipt, signatures)` on the **source** Router with the signatures sorted by ascending signer address. A solo keeper is simply a 1-of-1 set that signs and submits directly.

The source Router verifies exactly `ackThreshold` signatures, requires strictly ascending recovered signers (equality is impossible, so no duplicates), requires each signer to be a registered keeper, and if valid updates the receipt status to `Acknowledged`.

### Why this design

- **Cryptographic quorum:** No single keeper (below the threshold) can forge an ACK; each signature ties its signer to the exact outcome.
- **Finality guarantee:** Waiting for per-chain finality ensures keepers cannot attest to a message that might revert later.
- **Simplicity:** EIP-191 plus ascending-order dedup; no custom cryptography, no on-chain signature storage.
- **Destination never sends ACKs:** Only keepers sign. Destination contracts never call back to the source, eliminating circular dependencies and reducing attack surface.
- **Aggregator is a liveness-only SPOF:** If the aggregator dies, no acknowledgment can be submitted (liveness), but nothing invalid can ever be acknowledged (safety). Followers re-post their signatures on a timeout while the source still reports `Sent`, so an aggregator restart recovers automatically.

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

## 7. Retry and Failover

When a message sits unacknowledged — a bridge in its adapter set is down, or the single adapter of a 1-of-1 send stalled — anyone can re-transmit it, and the keeper does so automatically.

**Retry semantics:**

1. Any caller (the keeper's retry manager in practice) calls `Router.retryMessage(message, adapter)` on the source chain, specifying any allowed adapter.
2. Router checks that `MessageLib.id(message)` is in `Sent` status (so only the exact original bytes can be replayed) and that the adapter is allowed. There is no sender check: the caller pays the fee, and tampered bytes hash to an unknown id.
3. Router emits `MessageRetried(messageId, adapter)` and calls the adapter's `sendMessage()` method with the same encoded message.
4. On the destination, the retry is one more delivery vote. If the retrying adapter already delivered this id, the vote is rejected (`AlreadyDelivered`); a new adapter's vote counts toward the quorum and can be exactly the vote that completes it.
5. Once the quorum executes, later votes are silently accepted; the receiver never runs twice and the receipt is unchanged.
6. Keepers observe the (single) `MessageExecuted` event and acknowledge as usual.

**Keeper auto-failover:** the keeper reconstructs every outbound message from `MessageDispatched` (verifying the bytes hash to the observed id before ever spending gas), tracks which adapters were tried (`MessageSent`/`MessageRetried`) and which delivered (`MessageDeliveryProgress`), and when a message exceeds `retry.timeoutMs` without meeting its quorum, re-transmits it through an untried adapter that passes an `estimateFee` health check — up to `maxRetriesPerMessage` times.

**Why this works:**

- The messageId is invariant across retries, so destination vote accounting always recognizes retried messages.
- The adapter is swappable; a retry on a different bridge (e.g., from Chainlink to LayerZero) counts toward the same quorum.
- No double-execution. The receiver is protected by the quorum/idempotency check and never runs twice.
- Permissionless retry has no authority: it can only replay bytes the Router already committed to, so opening it up costs nothing in safety and buys automatic failover with zero role plumbing.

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
    Note over Sender: retry timeout expires (keeper's retry manager, or anyone)
    Sender->>RouterA: retryMessage(m, adapter2)
    activate RouterA
    RouterA->>RouterA: require MessageLib.id(m) has status Sent
    RouterA->>RouterA: require adapter2 allowed (permissionless caller)
    RouterA->>A2: sendMessage(dstChainId, encode(m))  — SAME messageId
    Note over RouterA: emit MessageRetried(id, adapter2)
    deactivate RouterA
    A2->>RouterB: deliver(m)
    alt adapter2 had not delivered yet
        RouterB->>RouterB: one more vote; executes receiver if quorum reached
    else adapter2 already delivered this id
        RouterB--xA2: revert AlreadyDelivered (per-adapter idempotency)
    end
```

## 8. Keeper

The keeper is an off-chain service that observes any number of chains, validates message execution under finality guarantees, co-signs acknowledgements, and drives delivery failover. The ack path is a stateless, asynchronous six-stage pipeline; the failover path is a parallel watcher/store/retry loop.

### Keeper Configuration

Each keeper instance is configured with a list of monitored chains — any topology works, since watchers read the source chain of each execution from the `MessageExecuted` event itself. Per chain:

- `chainId`: The on-chain identifier (e.g., 1 for Ethereum mainnet, 137 for Polygon).
- `rpc`: The RPC endpoint to query and listen for events.
- `router`: The address of the Router contract on this chain.
- `adapters`: Named adapter addresses, the candidate pool for automatic retries.
- `finality`: A per-chain finality policy (e.g., `{ type: "blockDepth", value: 12 }` for Ethereum, `{ type: "finalized" }` for Proof-of-Stake).

Plus a process-level `keeper` block — `privateKey`, `role` (`solo`, `aggregator` with a `listenPort`, or `follower` with an `aggregatorUrl`), the quorum's `keeperAddresses`, and `ackThreshold` — and a `retry` block (`enabled`, `timeoutMs`, `maxRetriesPerMessage`). A legacy top-level `keeperPrivateKey` still loads as a solo keeper.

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

6. **Ack Strategy:** Role-dependent handling of the signed ACK. A **solo** keeper submits `acknowledge(receipt, [sig])` on the source chain (read from the observation's `srcChainId`) directly. A **follower** POSTs `(receipt, signature, srcChainId)` to the aggregator's `/ack-signatures` endpoint and re-posts on a timeout while the source still reports `Sent`. The **aggregator** feeds its own and followers' signatures into a `SigCollector` — which verifies each against the keeper set and buckets by receipt digest — and submits the sorted quorum on-chain once `ackThreshold` distinct signatures exist.

Each stage is injection-friendly: implementations can be swapped without redesigning the pipeline — the 0.2 multi-keeper quorum changed only the last stage.

### Failover Loop

Alongside the ack pipeline, a solo or aggregator keeper with `retry.enabled` runs:

1. **Sent Watcher (per chain):** Tails the Router for `MessageDispatched` (captures the exact encoded message), `MessageSent`/`MessageRetried` (adapters tried), `MessageAcknowledged` (closes the record), and `MessageDeliveryProgress` (destination votes).
2. **Message Store:** Reconstructs each message and verifies the keeper-side `MessageLib.id` mirror against the observed id before storing — the keeper never spends gas on bytes it cannot prove are the original message.
3. **Retry Manager:** When a message exceeds `retry.timeoutMs` without meeting its delivery quorum (and is not acked, and has retries left), it picks an untried adapter (falling back to least-recently-tried), health-checks it via `estimateFee`, and submits `retryMessage{value: fee}` on the source chain. Each retry re-arms the timeout.

## 9. Future Extensions

The Bridgerton protocol's minimalist design makes it extensible without requiring a redesign. Multi-keeper ACK quorum, M-of-N bridge delivery quorum, keeper-driven failover, and N-chain topologies all shipped in 0.2 with zero adapter changes. Still ahead:

- **Token transfers via ITokenAdapter:** Message payloads can encode token transfer intent. A new `ITokenAdapter` interface allows receivers to unpack and execute token moves (e.g., minting, burning, or fee deductions) deterministically. Tokens stay in the payload; the Router never touches them.

- **Routing policies:** The quorum overload already accepts an explicit adapter set; a policy layer can be built on top (e.g., "use the cheapest bridge," "bias toward historically healthy lanes") without changing the message format or idempotency scheme.

- **Threshold signatures:** Instead of M concatenated keeper signatures, the ack path can move to a (k, n) threshold scheme (BLS/FROST) — one signature on-chain, same state machine.

- **Aggregator high availability:** The single ack aggregator is a liveness-only single point of failure. Follower re-posting already covers restarts; leader election or a shared signature store would remove the gap entirely.

In all cases, the Router's message ID generation, idempotency checks, and state machine remain constant. The protocol's "gravity" is its immutable message ID, not a centralized authority.
