# Bridgerton Security Analysis

## 1. Idempotency and Vote Counting

**Mechanism**

The destination Router keeps two structures per message ID: a per-adapter delivery map (`hasDelivered[messageId][adapter]`) and a vote counter (`deliveryCountOf`). Each allowed adapter can contribute exactly one delivery vote per message ID; a repeated delivery from the same adapter reverts (`AlreadyDelivered`). The receiver is executed exactly once — in the transaction whose vote reaches the message's quorum threshold, guarded by a `status[messageId] == None` check. Votes arriving after execution are recorded silently and never re-execute anything (reverting them would poison bridge lanes like CCIP that treat delivery reverts as lane failures).

**Guarantee**

At-most-once execution: the receiver function is invoked exactly once per message, no matter how many bridges deliver it, in what order, or how many times each retries.

**Implications**

Retry logic is safe for anyone. The same message can be re-sent through any allowed adapter without risk of double-execution; a new adapter's delivery counts toward the quorum, a repeat adapter's delivery is rejected. The guarantee is local to the destination Router and does not depend on network reliability or adapter behavior.

---

## 2. Delivery Quorum (M-of-N Bridges)

**Mechanism**

A quorum send transmits identical bytes through N adapters; the message's threshold M is a field of the message and is hashed into the message ID. The destination executes only when M distinct allowed adapters have delivered that exact ID. The Router owner sets a `minQuorum` floor; inbound messages with a smaller threshold revert.

**Guarantee**

Forging a message requires M independent allowed adapters to deliver matching bytes. With `minQuorum >= 2`, no single compromised bridge stack can execute anything on the chain. Tampering with any field — including the threshold itself — changes the message ID, so the tampered variant accumulates votes in its own bucket and can never satisfy the honest message's quorum; the honest message is starved (liveness loss), never corrupted (no safety loss).

**Implications**

The trust anchor on the destination is the owner-curated adapter allowlist plus the `minQuorum` policy. Applications choose their own trust/latency/cost point per message: 1-of-1 for cheap low-value traffic, 2-of-3 (or more, up to 8 adapters) for high-value traffic.

---

## 3. Replay Protection

**Mechanism**

Message IDs are unique per (srcChainId, dstChainId, sender, receiver, nonce, quorum, payloadHash) tuple. The Router increments its nonce after every send, ensuring no two messages share an ID.

Acknowledgments are signed over `(messageId, dstChainId, success, returnDataHash)`. The source Router's `acknowledge()` verifies exactly `ackThreshold` ECDSA signatures in strictly ascending signer order, each recovering to a registered keeper. The ACK can only be applied while the message status is Sent; a second ACK for the same message reverts.

**Guarantee**

A message cannot be replayed across different (src, dst, sender, receiver) pairs because the ID includes all identifiers. An ACK signature is bound to a specific message ID and outcome, so it cannot be replayed for a different message or a different execution result. Ascending-order verification makes duplicate signers impossible without any signature-tracking storage. An ACK cannot be applied twice because the status mutates from Sent to Acknowledged on the first success.

**Implications**

An attacker cannot forge a valid message by copying an existing ID. Fewer than `ackThreshold` compromised keepers cannot convince the source chain of a false outcome. `retryMessage` being permissionless adds no replay surface: it only re-transmits bytes whose hash is already registered as Sent, and destination vote accounting bounds its effect to at most one vote per adapter.

---

## 4. Reorg Handling

**Mechanism**

Each keeper observes the `MessageExecuted` event on the destination chain and applies a per-chain finality policy (block depth or the `finalized` tag) before reading the receipt from contract state. After finality, the keeper re-reads `statusOf`/`receiptOf` directly from the Router; if the state does not match the observed event (indicating a reorg), the observation is discarded.

**Guarantee**

Once finality is applied, the observed destination state cannot reorg away. Events are never trusted immediately. Because delivery progress is also state (`deliveryCountOf`), the same protection extends to quorum accounting.

**Implications**

Short-lived reorgs do not cause incorrect ACKs. If a delivery is rolled back before finality, the state check fails, no ACK is generated, the source stays Sent, and the retry path re-transmits.

---

## 5. Trust Assumptions

**Adapters**

Adapters are trusted for transport integrity and liveness of their own lane — nothing more. A malicious allowed adapter can deliver arbitrary bytes to the Router, but it contributes at most one vote per message ID, so it can only execute a fabricated message alone where 1-of-1 quorums are permitted. Chains that set `minQuorum >= 2` require collusion of multiple allowed adapters. The Router owner maintains the adapter allowlist, and adapters enforce trusted-remote peers per chain.

**Keepers**

Keepers are trusted for:
- **ACK honesty**: fewer than `ackThreshold` colluding keepers cannot forge an acknowledgment; `ackThreshold` colluding keepers can.
- **ACK liveness**: `ackThreshold` keepers plus the aggregator must be reachable for acknowledgments to land. The aggregator is a liveness-only single point of failure — it holds no signing authority beyond its own key, and followers re-post signatures on timeout so aggregator restarts self-heal.
- **Retry economy**: the retrying keeper spends its own gas; a buggy retry loop wastes keeper funds but cannot corrupt protocol state (bounded by `maxRetriesPerMessage` and the message-ID invariant check before any retry).

**Receivers**

Receiver functions are fully untrusted. The Router wraps receiver execution in try/catch. If the receiver reverts, the message is still marked Delivered with `success = false`. A malicious receiver cannot prevent delivery or corrupt Router state.

**Owner**

The Router owner can add or remove adapters, replace the keeper set and `ackThreshold` (`setKeepers`), and set the `minQuorum` floor. The owner is trusted not to allow a malicious adapter or appoint malicious keepers; owner authority remains the primary centralization point.

---

## 6. Production Deployment Hardening

**Mechanism**

The production deploy script (`packages/contracts/script/Deploy.s.sol`) enforces a minimum security profile by checking — before any contract deployment — that `minQuorum >= 2`, the keeper set has at least 2 members, and `ackThreshold >= 2`. This check is guarded by the `UNSAFE_SINGLE_OPERATOR` environment variable; if set to `true`, the check is bypassed to allow local/demo deployments to run with weaker settings. If not explicitly opted out, a deployment missing any required hardening reverts with a clear error message telling the operator which configuration to set.

**Guarantee**

A production deployment that silently defaults to 1-of-1 quorum and single-keeper acknowledgment cannot occur without an explicit, deliberate `UNSAFE_SINGLE_OPERATOR=true` opt-out. This prevents accidental deployments that forget to configure the hardened quorum profile.

**Implications**

Operators running `forge script Deploy.s.sol` in production must either set `MIN_QUORUM=2`, provide a multi-member `KEEPER_ADDRESSES` list, and set `ACK_THRESHOLD=2`, or explicitly acknowledge the risk by setting `UNSAFE_SINGLE_OPERATOR=true`. Local test scripts like `DeployLocal.s.sol` have no guard and continue to work with weaker defaults.

---

## 7. Keeper Quorum Operations

**Signature Format**

Each keeper signs the digest:
```
keccak256(abi.encode(messageId, dstChainId, success, returnDataHash))
```
using EIP-191 personal signing. The Router recovers each signature with `ecrecover` (via Solady's ECDSA), requires strictly ascending recovered addresses, requires each to satisfy `isKeeper`, and requires exactly `ackThreshold` signatures. This digest is unchanged from 0.1, so keeper signing infrastructure carries over — a solo keeper simply submits a one-element array.

**Aggregation**

Followers POST `(receipt, signature, srcChainId)` to the aggregator over HTTP. The aggregator verifies every incoming signature against the keeper set and buckets it **by receipt digest**, so keepers that disagree about `success`/`returnDataHash` can never be combined into one submission. Signature buckets live in memory; a restart loses them and follower re-posting rebuilds them.

**Operational guidance**

- Distribute keeper keys across independent custody solutions; the quorum's value is the independence of its members.
- Front the aggregator's HTTP endpoint with TLS/network isolation when keepers cross untrusted networks (signatures are public attestations, but the endpoint is a DoS surface).
- Rotate the keeper set with `setKeepers` on every chain when a key is compromised; old keys are rejected immediately.
- For larger quorums, migrate to a threshold-signature scheme (one on-chain signature) — the `acknowledge()` shape accommodates it without state-machine changes.
