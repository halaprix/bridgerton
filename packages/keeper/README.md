# @bridgerton/keeper

The keeper service orchestrates a six-stage pipeline to reliably acknowledge cross-chain messages:

1. **Watcher** — Listen for `MessageExecuted` and `MessageAcknowledged` events on destination chains.
2. **Observation Queue** — Buffer observations of message outcomes until finality is assured.
3. **Finality Monitor** — Wait for sufficient block confirmations or finalized state per chain config.
4. **Verifier** — Fetch router state to confirm message execution and receipt data.
5. **Signer** — Construct and sign acknowledgment receipts with the keeper's private key (EIP-191).
6. **Ack Strategy** — Role-dependent submission: a solo keeper transmits `acknowledge(receipt, [sig])` directly; followers post signatures to the aggregator; the aggregator collects the M-of-N quorum and submits it on the source chain.

**Principle:** Events are never trusted immediately. Observations advance through the pipeline only after finality is confirmed and contract state is re-verified.

Alongside the ack pipeline, a solo/aggregator keeper with `retry.enabled` runs the **delivery failover loop**: per-chain sent-watchers reconstruct every outbound message from `MessageDispatched` (id-verified before storage), track adapters tried and destination quorum votes, and the retry manager re-transmits stalled messages through untried adapters via the permissionless `retryMessage`.

<!-- DIAGRAM: keeper-pipeline -->
```mermaid
flowchart TD
    W["Watcher<br/><i>polls getLogs for MessageExecuted per destination chain</i>"]
    Q["Observation Queue<br/><i>in-memory FIFO, dedup by messageId</i>"]
    F["Finality Monitor<br/><i>per-chain policy: block depth or 'finalized' tag</i>"]
    V["Verifier<br/><i>re-reads statusOf/receiptOf from contract state</i>"]
    S["Signer<br/><i>EIP-191 signature over the ACK digest</i>"]
    A["Ack Strategy<br/><i>solo: submit; follower: post to aggregator; aggregator: collect quorum + submit acknowledge(receipt, sigs)</i>"]

    W -->|Observation| Q
    Q -->|final only| F
    F --> V
    V -->|"AckReceipt"| S
    V -.->|"mismatch / reorg → drop"| Q
    S -->|signature| A
    A -->|"status: Sent → Acknowledged"| DONE(["source Router updated"])
```

## Configuration

Create a JSON configuration file (see `config.example.json`) with the following structure:

```json
{
  "chains": [
    {
      "chainId": 11155111,
      "name": "sepolia",
      "rpc": "https://rpc.sepolia.org",
      "router": "0x...",
      "adapters": { "ccip": "0x...", "layerzero": "0x..." },
      "finality": {
        "type": "blocks",
        "depth": 5
      }
    }
  ],
  "keeper": {
    "privateKey": "0x0000000000000000000000000000000000000000000000000000000000000001",
    "role": "solo",
    "keeperAddresses": [],
    "ackThreshold": 1
  },
  "retry": { "enabled": false, "timeoutMs": 60000, "maxRetriesPerMessage": 3 },
  "ackTimeoutMs": 600000,
  "pollIntervalMs": 5000
}
```

A legacy top-level `keeperPrivateKey` (the 0.1 schema) still loads as a solo keeper with retry disabled.

### Configuration Fields

| Field | Type | Description |
|-------|------|-------------|
| `chains` | `ChainConfig[]` | Non-empty array of supported networks (any topology; no chain pairing needed). |
| `keeper` | `KeeperIdentityConfig` | Identity + quorum block (see below). |
| `retry` | `RetryConfig` | Delivery failover: `{ enabled, timeoutMs, maxRetriesPerMessage }`. |
| `ackTimeoutMs` | `number` | Milliseconds a follower waits before re-posting a signature for a still-Sent message. |
| `pollIntervalMs` | `number` | Milliseconds between pipeline ticks and event polls. |

### KeeperIdentityConfig Fields

| Field | Type | Description |
|-------|------|-------------|
| `privateKey` | `0x${string}` | 64 hex digits (after 0x prefix); this process's ECDSA signer. |
| `role` | `'solo' \| 'aggregator' \| 'follower'` | Quorum role. Solo signs and submits 1-of-1 directly. |
| `listenPort` | `number` | Aggregator only: port for the `/ack-signatures` HTTP endpoint. |
| `aggregatorUrl` | `string` | Follower only: base URL of the aggregator. |
| `keeperAddresses` | `0x${string}[]` | All quorum members (used to verify incoming signatures). |
| `ackThreshold` | `number` | Signatures required per acknowledgment; must match the Router's `ackThreshold`. |

### ChainConfig Fields

| Field | Type | Description |
|-------|------|-------------|
| `chainId` | `number` | EVM chain identifier. |
| `name` | `string` | Human-readable name (e.g., "sepolia", "ethereum"). |
| `rpc` | `string` | JSON-RPC endpoint URL. |
| `router` | `0x${string}` | Router contract address on this chain. |
| `adapters` | `Record<string, 0x${string}>` | Named adapter addresses; the candidate pool for automatic retries. |
| `finality` | `object` | Finality policy: `{ type: "blocks", depth: N }` or `{ type: "finalized" }`. |

**Finality Policies:**

- `{ "type": "blocks", "depth": 5 }` — Wait for 5 block confirmations before considering a message final.
- `{ "type": "finalized" }` — Use the chain's finalized block tag (e.g., Beacon API for Ethereum).

## Acknowledgment Digest and Signature Compatibility

The keeper must sign acknowledgments with a specific byte-compatible digest that matches the Router's verification:

**Router (Solidity):**
```solidity
// From MessageLib.sol
function receiptDigest(Receipt memory r) internal pure returns (bytes32) {
    return keccak256(abi.encode(r.messageId, r.dstChainId, r.success, r.returnDataHash));
}
```

**Keeper (TypeScript):**
```typescript
// From signer.ts
export function ackDigest(r: AckReceipt): `0x${string}` {
  return keccak256(
    encodeAbiParameters(parseAbiParameters('bytes32, uint64, bool, bytes32'), [
      r.messageId,
      r.dstChainId,
      r.success,
      r.returnDataHash,
    ]),
  );
}
```

The pinned-vector test in `packages/keeper/test/signer.test.ts` guards this byte-for-byte equivalence forever. If the ABI parameter order or encoding changes, the test breaks before signatures reach the chain.

## Automatic Delivery Failover

With `retry.enabled` (solo/aggregator roles only — followers never retry), the keeper re-transmits messages that sit below their delivery quorum past `retry.timeoutMs`:

1. `MessageDispatched` events provide the exact encoded message; the keeper verifies its own `MessageLib.id` mirror against the observed id before storing (guarded by a pinned forge vector in `test/messageStore.test.ts`) — guessed bytes are never retried.
2. `MessageSent`/`MessageRetried` record which adapters were tried; `MessageDeliveryProgress` tracks destination votes; `MessageAcknowledged` closes the record.
3. On timeout, the retry manager picks an untried adapter (falling back to least-recently-tried), health-checks it with `estimateFee`, and submits `retryMessage{value: fee}` — up to `maxRetriesPerMessage` times, re-arming the timeout after each attempt.

Retries are permissionless on-chain: they can only replay the exact registered bytes, and destination vote accounting caps each adapter at one vote.

```typescript
// From index.ts - monitoring loop
setInterval(async () => {
  try {
    const res = await tick({...});
    if (res.acked > 0 || res.dropped > 0 || res.deferred > 0) {
      console.log(`[tick] acked=${res.acked} dropped=${res.dropped} deferred=${res.deferred}`);
    }
  } catch (err) {
    console.error('[tick error]', err);
  }
}, cfg.pollIntervalMs);
```

## Build & Test

```bash
# Build
pnpm --filter @bridgerton/keeper exec tsc

# Run tests
pnpm --filter @bridgerton/keeper test
```

## Running

```bash
# Run with default config (config.example.json)
pnpm --filter @bridgerton/keeper start

# Run with custom config file
node dist/index.js /path/to/config.json
```

## Type Exports

- `ChainConfig` — Single chain configuration.
- `KeeperConfig` — Top-level keeper configuration.
- `KeeperIdentityConfig` / `KeeperRole` — Identity and quorum settings.
- `RetryConfig` — Delivery failover settings.
- `Observation` — Observed message outcome.
- `AckReceipt` — Acknowledgment receipt data.
- `CrossChainMessage` — Reconstructed MessageLib.Message mirror used for retries.

## Config Loading

```typescript
import { loadConfig } from '@bridgerton/keeper/config';
const config = loadConfig('./config.json');
```

The loader performs strict validation and throws descriptive errors for missing or malformed fields.
