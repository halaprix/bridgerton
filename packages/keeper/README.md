# @bridgerton/keeper

The keeper service orchestrates a six-stage pipeline to reliably acknowledge cross-chain messages:

1. **Watcher** — Listen for MessageExecuted and MessageAcknowledged events on source chains.
2. **Observation Queue** — Buffer observations of message outcomes until finality is assured.
3. **Finality Monitor** — Wait for sufficient block confirmations or finalized state per chain config.
4. **Verifier** — Fetch router state to confirm message execution and receipt data.
5. **Signer** — Construct and sign acknowledgment receipts with the keeper's private key.
6. **Ack Sender** — Transmit signed acknowledgments to destination chain routers.

**Principle:** Events are never trusted immediately. Messages advance through the pipeline only after finality is confirmed and state is verified.

<!-- DIAGRAM: keeper-pipeline -->

## Configuration

Create a JSON configuration file (see `config.example.json`) with the following structure:

| Field | Type | Description |
|-------|------|-------------|
| `chains` | `ChainConfig[]` | Non-empty array of supported networks. |
| `keeperPrivateKey` | `0x${string}` | 64 hex digits (after 0x prefix); signer for acknowledgments. |
| `ackTimeoutMs` | `number` | Milliseconds to wait for acknowledgment before timeout. |
| `pollIntervalMs` | `number` | Milliseconds between observation polls. |

### ChainConfig

| Field | Type | Description |
|-------|------|-------------|
| `chainId` | `number` | EVM chain identifier. |
| `name` | `string` | Human-readable name (e.g., "sepolia", "ethereum"). |
| `rpc` | `string` | RPC endpoint URL. |
| `router` | `0x${string}` | Router contract address (40 hex digits after 0x). |
| `finality` | `object` | Finality criteria: `{ type: "blocks", depth: number }` or `{ type: "finalized" }`. |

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
