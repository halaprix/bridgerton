# Bridgerton Design Decisions

## 1. Router owns the protocol; adapters are dumb byte pipes

**Decision**

All protocol logic resides in the Router contract. Adapters implement only the BaseAdapter interface and transport bytes between chains without knowledge of message structure, semantics, or validity. The Router is the single point of truth for message state, delivery status transitions, receipt persistence, and acknowledgment verification.

**Why**

Concentrating protocol invariants in one contract eliminates inconsistency between implementations. Audit scope is focused and bounded — the Router's state machine, idempotency guarantees, and ACK mechanics need review once, not once per adapter. Adapters cannot accidentally diverge from protocol rules or introduce their own replay vectors. The Router can be deployed identically across chains, making chain-to-chain behavior predictable and composable.

**Trade-off**

The Router contract is larger and more complex than if protocol concerns were distributed across adapters. This increases the per-chain contract size and gas costs. Upgrading protocol logic requires coordinating Router updates across all chains. A single Router bug affects all adapters simultaneously, making thorough audit essential.

---

## 2. Keeper-generated ACK instead of contract-sent ACK from destination

**Decision**

Acknowledgments are created off-chain by the trusted keeper after observing message delivery on the destination chain. The keeper signs an EIP-191 digest over `(messageId, dstChainId, success, returnDataHash)` and calls `acknowledge()` on the source Router, which verifies the ECDSA signature. The destination Router does not initiate a cross-chain message back to the source.

**Why**

A second cross-chain message for every ACK would double the adapter cost and latency. Generating the ACK off-chain is stateless and cheap. Placing trust in the keeper is explicit and auditable, and the keeper can be rotated or upgraded without re-deploying Routers. The signature scheme is versioned in the contract, so transitioning to threshold signatures or a quorum does not require on-chain changes to Router logic — only the signature verification in `acknowledge()`. The source Router controls which addresses it trusts for ACKs, maintaining the invariant that ACK verification is deterministic and local.

**Trade-off**

ACK liveness and honesty in V1 depend entirely on the keeper. A malicious or offline keeper can prevent ACKs from being recorded, leaving senders' messages in the Sent state indefinitely and causing retries. If the keeper becomes unavailable, there is no automatic fallback in V1 (quorum logic must be added later). The keeper's private key is a critical security asset and must be protected in custody.

---

## 3. Adapter passed as an explicit parameter per send, no routing policy engine

**Decision**

The caller specifies which adapter contract address to use when sending a message via the `send()` function. There is no built-in adapter selection policy, failover logic, or routing engine in the Router. Callers choose the adapter directly, and retries of the same message can use a different adapter if desired.

**Why**

Deferring a routing policy avoids over-engineering for an unknown feature set. Policies can be layered on top later — through a routing wrapper contract, an off-chain dispatcher, or governance upgrades — without redesigning the Router. Keeping the Router simple reduces audit scope. An explicit parameter is transparent: the caller is responsible for choosing a trusted, allowed adapter, which is safer than implicit routing based on complex rules.

**Trade-off**

Callers must know which adapters are enabled and suitable for their use case. If a primary adapter fails, the sender must manually retry with a different adapter address. There is no built-in load-balancing, failover, or priority ordering across adapters. Onboarding users requires documenting adapter addresses and capabilities per chain.

---

## 4. Single keeper V1 with a quorum-ready signature interface

**Decision**

V1 uses a single EOA keeper. The keeper address is stored in the Router and cannot be changed by adapters or external callers. ACK verification in `acknowledge()` performs ECDSA signature recovery and compares the recovered address to the trusted keeper. The signature format follows EIP-191 personal signing, ensuring compatibility with standard tooling.

**Why**

A single keeper is fast and cost-effective for V1. The signature interface is quorum-ready: multi-sig, threshold, or BLS aggregation require only replacing the signature verification logic in `acknowledge()`, not the entire Router architecture. Keeping a single keeper initially allows the team to prove the model works before committing to operational complexity of a quorum. The keeper address is mutable by the Router owner, enabling swift rotation if the key is compromised.

**Trade-off**

Security is centralized on a single signer in V1. If the keeper key is lost, the entire source chain becomes unable to receive ACKs until a new keeper is appointed. A compromised keeper can forge false ACKs, causing messages to be marked as delivered and acknowledged when they were not. Upgrade to a quorum requires a code change and re-deployment; there is no automatic path to decentralization without active governance.

---

## 5. Nonce-based deterministic messageId

**Decision**

The Router maintains a per-sender nonce. The message ID is computed as `keccak256(abi.encode(srcChainId, dstChainId, sender, receiver, nonce, keccak256(payload)))`. Nonce increments after every successful send, ensuring each message has a unique ID.

**Why**

A deterministic, nonce-based ID provides replay protection across both chains: the same message ID can only be delivered once on the destination (checked by comparing message state to the ID), and the same message can only be acknowledged once on the source. Retries reuse the same ID, so idempotency is ensured without adding extra state. The ID is cheap to compute and verify. Using the sender's nonce also prevents off-chain prediction of message IDs — the ID depends on the Router's internal nonce counter, which is private state.

**Trade-off**

The ID cannot be fully predicted off-chain before the send transaction lands on-chain, since the nonce is mutable state. This makes composable ID generation (e.g., for immediate local lookups before the transaction confirms) more complex. If a sender wishes to know the ID in advance, they must either query the current nonce from the contract or trust a local simulation.

---

## 6. Receipts persisted on-chain rather than event-only

**Decision**

For each delivered message, the Router stores a receipt in contract state, including the message ID, delivery status, execution success, and return data hash. The receipt is persisted whether the receiver execution succeeds or fails.

**Why**

On-chain receipts are reorg-safe: a keeper finality policy ensures blocks are finalized before the keeper reads state, so a message state cannot be rolled back after the keeper observes delivery. Relying on events alone is unsafe because events can disappear in a reorg. On-chain receipts are composable: downstream contracts can inspect message delivery status directly without relying on off-chain event indexing. The receipt is the source of truth for idempotency checks on retry: if the destination Router sees a message ID in its receipt map, the message is not redelivered, regardless of network conditions or event log consistency.

**Trade-off**

Every delivered message incurs additional SSTORE operations, increasing gas costs for delivery. If the majority of messages are never retried, the storage is wasted. In chains with high storage costs (such as Ethereum mainnet), the per-message overhead is more significant. Clearing old receipts requires a separate pruning mechanism or governance action.

---

## 7. Vendored minimal protocol interfaces instead of importing CCIP/LZ/Wormhole SDKs

**Decision**

The Router defines minimal, abstract interfaces for adapter behaviors (e.g., `IAdapter.quote()`, `IAdapter.send()`) within the Bridgerton codebase. Adapters implement these interfaces. Bridgerton does not depend on CCIP, LayerZero, Wormhole, or other protocol SDKs as first-class dependencies.

**Why**

Minimal dependencies reduce the audit surface and the risk of transitive vulnerabilities in external SDK versions. The Bridgerton team controls the interface versioning, ensuring consistency across all adapters. Bundling dependencies with external protocols increases code bloat and compile time. A minimal interface is easier to understand and less prone to hidden side effects from external library updates. Vendoring interfaces keeps Bridgerton self-contained and portable.

**Trade-off**

The Bridgerton team must track upstream protocol interface changes manually and update adapters accordingly. There is no automatic compatibility with new SDK versions. If a protocol introduces a breaking change (e.g., CCIP's IRouterClient interface changes), the corresponding Bridgerton adapter must be updated and re-audited. The team bears the burden of compatibility maintenance rather than delegating it to SDK maintainers.
