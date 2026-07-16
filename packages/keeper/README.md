# @bridgerton/keeper

The keeper service orchestrates a six-stage pipeline to reliably acknowledge cross-chain messages:

1. **Watcher** — Listen for `MessageExecuted` and `MessageAcknowledged` events on destination chains.
2. **Observation Queue** — Buffer observations of message outcomes until finality is assured.
3. **Finality Monitor** — Wait for sufficient block confirmations or finalized state per chain config.
4. **Verifier** — Fetch router state to confirm message execution and receipt data.
5. **Signer** — Construct and sign acknowledgment receipts with the keeper's private key (EIP-191).
6. **Ack Sender** — Transmit signed acknowledgments to source chain routers.

**Principle:** Events are never trusted immediately. Observations advance through the pipeline only after finality is confirmed and contract state is re-verified.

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
      "finality": {
        "type": "blocks",
        "depth": 5
      }
    }
  ],
  "keeperPrivateKey": "0x0000000000000000000000000000000000000000000000000000000000000001",
  "ackTimeoutMs": 600000,
  "pollIntervalMs": 5000
}
```

### Configuration Fields

| Field | Type | Description |
|-------|------|-------------|
| `chains` | `ChainConfig[]` | Non-empty array of supported networks. |
| `keeperPrivateKey` | `0x${string}` | 64 hex digits (after 0x prefix); ECDSA signer for acknowledgments. |
| `ackTimeoutMs` | `number` | Milliseconds to wait for acknowledgment before timeout (V1: logs suggestion only). |
| `pollIntervalMs` | `number` | Milliseconds between pipeline ticks and event polls. |

### ChainConfig Fields

| Field | Type | Description |
|-------|------|-------------|
| `chainId` | `number` | EVM chain identifier. |
| `name` | `string` | Human-readable name (e.g., "sepolia", "ethereum"). |
| `rpc` | `string` | JSON-RPC endpoint URL. |
| `router` | `0x${string}` | Router contract address on this chain. |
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

## Retry and Acknowledgment Timeout Tracking

The V1 keeper logs retry suggestions when an acknowledgment has not been received after `ackTimeoutMs` milliseconds. This is diagnostic only—no automatic retry is performed.

The retry/timeout tracker monitors sent messages and logs recommendations to the operator. In a future production deployment, this could feed into automated retry orchestration or alerting systems.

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
- `Observation` — Observed message outcome.
- `AckReceipt` — Acknowledgment receipt data.

## Config Loading

```typescript
import { loadConfig } from '@bridgerton/keeper/config';
const config = loadConfig('./config.json');
```

The loader performs strict validation and throws descriptive errors for missing or malformed fields.
