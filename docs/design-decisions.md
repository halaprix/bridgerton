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

Acknowledgments are created off-chain by trusted keepers after observing message delivery on the destination chain. Each keeper signs an EIP-191 digest over `(messageId, dstChainId, success, returnDataHash)` and the quorum of signatures is submitted to `acknowledge()` on the source Router, which verifies each ECDSA signature. The destination Router does not initiate a cross-chain message back to the source.

**Why**

A second cross-chain message for every ACK would double the adapter cost and latency. Generating the ACK off-chain is stateless and cheap. Placing trust in the keeper is explicit and auditable, and the keeper can be rotated or upgraded without re-deploying Routers. The signature scheme is versioned in the contract, so transitioning to threshold signatures or a quorum does not require on-chain changes to Router logic — only the signature verification in `acknowledge()`. The source Router controls which addresses it trusts for ACKs, maintaining the invariant that ACK verification is deterministic and local.

**Trade-off**

ACK honesty depends on the keeper set: below-threshold collusion cannot forge an ACK, but `ackThreshold` colluding keepers can. ACK liveness depends on `ackThreshold` keepers (plus the aggregator, see decision 10) staying online; if too many go offline, messages sit in the Sent state until the owner rotates the set. Keeper private keys remain critical security assets.

---

## 3. Adapters passed as explicit parameters per send, no routing policy engine

**Decision**

The caller specifies which adapter contract address(es) to use when sending a message — a single adapter for a 1-of-1 send, or an explicit set plus a quorum threshold for redundant sends. There is no built-in adapter *selection* policy or routing engine in the Router; failover exists, but as a permissionless retry primitive driven off-chain (see decision 9), not as on-chain routing logic.

**Why**

Deferring a routing policy avoids over-engineering for an unknown feature set. Policies can be layered on top later — through a routing wrapper contract, an off-chain dispatcher, or governance upgrades — without redesigning the Router. Keeping the Router simple reduces audit scope. An explicit parameter is transparent: the caller is responsible for choosing trusted, allowed adapters, which is safer than implicit routing based on complex rules.

**Trade-off**

Callers must know which adapters are enabled and suitable for their use case. There is no built-in load-balancing or priority ordering across adapters. Onboarding users requires documenting adapter addresses and capabilities per chain.

---

## 4. M-of-N keeper set with single-keeper mode as a 1-of-1 quorum

**Decision**

The Router stores an owner-managed keeper set and an `ackThreshold`. ACK verification in `acknowledge()` recovers exactly `ackThreshold` EIP-191 signatures, requires strictly ascending recovered signer addresses (which enforces uniqueness without extra storage), and requires each signer to be a set member. A single-keeper deployment is simply a 1-of-1 set — there is one code path, not two.

**Why**

One verification path keeps the audit surface minimal; the 0.1 single-sig branch was deleted rather than kept alongside the quorum branch. Ascending-order dedup is O(1) storage and the sorting burden falls on the off-chain aggregator, where it is trivial. The set and threshold are owner-mutable (`setKeepers`), enabling swift rotation if a key is compromised, without redeployment.

**Trade-off**

Concatenated ECDSA signatures cost O(M) calldata and recovery gas per acknowledgment — acceptable for small quorums; large quorums should migrate to threshold signatures (BLS/FROST), which slot into the same `acknowledge()` shape. Keeper-set governance is centralized in the Router owner.

---

## 5. Nonce-based deterministic messageId

**Decision**

The Router maintains a global nonce. The message ID is computed as `keccak256(abi.encode(srcChainId, dstChainId, sender, receiver, nonce, quorum, keccak256(payload)))`. Nonce increments after every successful send, ensuring each message has a unique ID. The delivery quorum threshold is part of the ID, making it tamper-evident in transit.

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

---

## 8. M-of-N before execute, not redundant first-wins

**Decision**

A quorum send fans one logical message out through N adapters, and the destination Router executes the receiver only after M distinct allowed adapters have delivered matching bytes. The alternative — execute on the first delivery and treat the rest as redundancy — was rejected. The adapter *set* is deliberately not part of the message: any owner-allowed adapter contributes one vote per messageId, and the threshold M is hashed into the messageId itself.

**Why**

First-wins redundancy improves liveness but not trust: a single compromised bridge still forges arbitrary messages. M-of-N before execute means an attacker must compromise M independent bridge stacks to fabricate one message, and the owner-set `minQuorum` floor lets a destination chain refuse 1-of-1 traffic outright. Hashing M into the id makes threshold tampering self-defeating (the tampered message lands in a different id bucket and starves), while leaving the adapter set out of the message is what allows failover through an adapter that was not in the original send.

**Trade-off**

Latency is governed by the M-th fastest bridge rather than the fastest, and the sender pays N bridge fees for one message. A malicious *allowed* adapter can still vote for a fabricated message; the security claim is that fabrication requires M such adapters, so the owner's adapter curation and `minQuorum` remain load-bearing.

---

## 9. Permissionless retryMessage as the failover primitive

**Decision**

`retryMessage(message, adapter)` dropped its original-sender check. Anyone may re-transmit a message that is registered as `Sent` on the source Router, through any allowed adapter, paying the fee themselves.

**Why**

Retry carries no authority: it can only replay the exact bytes the Router already committed to (anything else hashes to an unknown id and reverts `InvalidStatus`), and the destination counts at most one vote per adapter regardless of how many times the bytes arrive. Since the operation is safe for anyone to call, restricting it only hurt liveness — with it open, the keeper's failover loop needs zero role plumbing, no new trusted party, and no Router state: it just watches for stalled quorums and re-transmits through a healthy adapter.

**Trade-off**

Griefing is bounded but real: a stranger can re-send someone's message through an expensive adapter — at the stranger's own expense, with no effect on protocol state beyond a possible extra vote. Senders who consider even that undesirable can treat it as the cost of the failover property.

---

## 10. Single ack aggregator accepted as a liveness-only SPOF

**Decision**

Multi-keeper acknowledgment runs as N independent processes: followers sign and POST signatures over plain HTTP to one aggregator, which collects the quorum and submits it on-chain. Shared-store coordination (Redis/Postgres) and single-process-multi-key designs were rejected for 0.2.

**Why**

The aggregator holds no safety authority — it cannot forge signatures, and the Router verifies every quorum on-chain — so its failure can only delay acknowledgments, never corrupt them. Followers re-post their signatures on a timeout while the source router still reports `Sent`, so an aggregator restart (which loses its in-memory signature buckets) recovers without operator action. Plain `node:http` + `fetch` keeps the keeper dependency-free; a shared store would add an operational component to every deployment for a beta.

**Trade-off**

Acknowledgment liveness has a single point of failure until the aggregator is made highly available (leader election or a shared signature store). Signatures travel unencrypted HTTP; they are public-by-design attestations, but deployments crossing untrusted networks should still front the aggregator with TLS.
