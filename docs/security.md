# Bridgerton Security Analysis

## 1. Idempotency

**Mechanism**

The destination Router maintains a status map for each message ID. Before delivering a message, the Router checks that `status[messageId] == None`. If the status is already Sent, Delivered, or Acknowledged, the delivery is rejected with a revert. After successful delivery, the status is updated to Delivered; after acknowledgment, it is updated to Acknowledged.

**Guarantee**

A message can only be executed once on the destination chain. If a sender retries a message (possibly through a different adapter or after a network glitch), the second delivery attempt is rejected at the contract level. This ensures at-most-once semantics: the receiver function is invoked exactly once per message, even if the message arrives multiple times via the adapter.

**Implications**

Sender-side retry logic is safe. A sender can resend the same message (with the same ID) through any allowed adapter without risk of double-execution on the destination. The idempotency guarantee is local to the destination Router and does not depend on network reliability or adapter behavior.

---

## 2. Replay Protection

**Mechanism**

Message IDs are unique per (srcChainId, dstChainId, sender, receiver, nonce, payloadHash) tuple. The Router increments the sender's nonce after every successful send, ensuring that no two messages from the same sender have the same ID.

Acknowledgments are signed over `(messageId, dstChainId, success, returnDataHash)`. The source Router's `acknowledge()` function verifies the ECDSA signature and compares the recovered signer to the trusted keeper address. The ACK can only be applied if the message status is Sent; a second ACK for the same message reverts.

**Guarantee**

A message cannot be replayed across different (src, dst, sender, receiver) pairs because the ID includes all four identifiers. An ACK signature is bound to a specific message ID and outcome, so an ACK cannot be replayed for a different message or for a different execution result (success vs. failure). An ACK cannot be applied twice because the status is mutated from Sent to Acknowledged after the first successful call to `acknowledge()`.

**Implications**

An attacker cannot forge a valid message by copying an existing message's ID and sending it to a different receiver. An attacker cannot trick the source chain into believing a message succeeded if it actually failed (the returnDataHash in the ACK must match the actual execution result). A compromised adapter cannot generate valid ACKs; only the trusted keeper can produce valid signatures. An ACK observed in a reorg is not re-applied to the state machine because the status check enforces a state transition rule.

---

## 3. Reorg Handling

**Mechanism**

The keeper observes the `MessageExecuted` event on the destination chain and applies a finality policy before reading the receipt from contract state. The finality policy is per-chain and may be specified as a block depth (e.g., "wait for 12 blocks") or as a tagged finality mechanism (e.g., "wait for the finalized tag on Beacon consensus chains").

After finality is met, the keeper reads the receipt directly from the destination Router's state (not from the event log). The receipt includes the message ID, status, execution success flag, and returnDataHash. If the receipt state matches the event that was observed, the keeper generates the ACK. If the state does not match (indicating a reorg has occurred), the observation is discarded.

**Guarantee**

Once the keeper applies the finality policy, the state it observes on the destination chain is guaranteed not to reorg away. Events are not trusted immediately; the keeper re-validates the state after finality to detect reorgs that may have occurred before finality was reached. If a reorg changes the delivered state of a message, the keeper will detect the mismatch and not generate an ACK for the stale observation.

**Implications**

Short-lived reorgs do not cause the keeper to emit incorrect ACKs. If a message is temporarily delivered and then rolled back before finality, the keeper's state check will fail and the ACK will not be generated. The source chain will not mark the message as delivered (status will remain Sent) and the sender can retry. Cross-chain message delivery is safe with respect to chain reorganizations.

---

## 4. Trust Assumptions

**Adapters**

Adapters are responsible for transporting message bytes between chains without modification. An adapter is trusted for:
- **Transport integrity**: the adapter delivers the exact bytes sent by the Router without corruption.
- **Liveness**: the adapter eventually delivers the message (or the sender retries).

A malicious adapter could forge deliveries (calling the destination Router's `receiveMessage()` with arbitrary bytes). To mitigate, the Router owner maintains an allowlist of approved adapters, and only allowed adapters can send messages on behalf of callers. Adapters are also bound to trusted-remote configurations per chain, ensuring that an adapter instance on chain A will only accept messages from a known Router instance on chain B.

**Keeper**

The keeper is trusted for:
- **ACK honesty**: the keeper only generates ACKs for messages that were actually delivered and executed. A malicious keeper could generate false ACKs, causing messages to be marked as delivered when they were not.
- **ACK liveness**: the keeper eventually observes and acknowledges delivered messages. An offline or slow keeper delays ACKs but does not compromise correctness (retries will be triggered after an ACK timeout).

In V1, the keeper is a single EOA. If the keeper's private key is compromised, an attacker can forge ACKs for any message. If the keeper is offline, ACKs are delayed or unavailable until it comes back online.

**Receivers**

Receiver functions are fully untrusted. The Router wraps receiver execution in a try-catch block. If the receiver reverts, the message is still marked as Delivered (not Failed); the revert reason is recorded in the returnDataHash so the sender can inspect what went wrong. A malicious receiver cannot prevent the message from being delivered or cause the Router to misbehave.

**Owner**

The Router owner can:
- Add or remove adapters from the allowlist.
- Rotate the keeper address.
- Upgrade the Router contract (if UUPS or similar pattern is used).

The owner is trusted not to add a malicious adapter or appoint a malicious keeper. The owner's authority is necessary but represents a centralization point in V1.

---

## 5. Keeper Assumptions and Upgrade Path

**V1 Assumptions**

The keeper is a single EOA. The private key is held in a secure custody solution (e.g., hardware wallet, key management service). ACKs are signed using EIP-191 personal signing (the `\x19Ethereum Signed Message:\n32` prefix). The `acknowledge()` function on the Router performs ECDSA signature recovery using `ecrecover()` and checks that the recovered address matches the trusted keeper address stored in the contract.

**Signature Format**

The digest signed by the keeper is:
```
keccak256(abi.encode(messageId, dstChainId, success, returnDataHash))
```

The keeper signs this digest using EIP-191, producing a signature (v, r, s). The Router verifies the signature by recovering the signer's address and comparing it to the stored keeper address.

**Documented Upgrade Path**

To transition to a quorum or threshold signature scheme:

1. **No Router contract changes required for the interface**. The `acknowledge()` function signature remains the same.

2. **Replace the signature verification logic**. Instead of `ecrecover()`, implement the appropriate signature aggregation or threshold scheme (e.g., call a precompiled BLS verification, aggregate multiple ECDSA signatures, or delegate to a trusted multi-sig contract).

3. **Update the keeper address** to point to the quorum contract or aggregator contract (if using a delegated model) or store a list of keepers (if using multi-sig).

4. **Deploy the updated Router** to all chains or upgrade via a proxy.

**Operational Implications**

- V1 requires key custody and operational discipline to prevent key loss or compromise.
- Transition to a quorum is additive — new Router deployments can use quorum logic from the start.
- Existing V1 deployments can be upgraded to quorum logic by re-deploying the Router or calling an upgrade function (if the Router uses a proxy pattern).
- The upgrade path is transparent and documented in the Router source code, reducing surprise and misconfiguration.
