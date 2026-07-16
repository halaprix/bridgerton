# Bridgerton

A lightweight, modular cross-chain messaging framework.

## Why Bridgerton

Bridgerton follows KISS principles: the Router owns the protocol, adapters are thin byte pipes, the keeper signs acknowledgments, and minimal dependencies keep contracts small and auditable (Solady only on-chain). Every component has a single responsibility, audit scope is bounded, and the system is designed for composability over complexity.

**Status:** 0.1.0 — beta. Interfaces may change; do not use in production yet.

## Architecture at a Glance

- **Routers** — One per chain. Generate deterministic message IDs, enforce idempotency, store receipts, execute receivers, process keeper ACKs.
- **Adapters** — Pluggable transport layer. Move bytes across specific bridges (CCIP, LayerZero, Wormhole, future). Zero business logic; just glue and chain ID mapping.
- **Keeper** — Off-chain service. Observe `MessageExecuted` events, apply finality, sign receipts, relay ACKs back to source.
- **Receivers** — User contracts. Implement `IBridgertonReceiver` to handle incoming messages idempotently.
- **Message Flow** — Sender calls Router.send(adapter, receiver, payload) → adapter relays → destination Router executes → keeper signs → source acknowledges.
- **Retry Semantics** — Retries use the same message ID; destination rejects re-execution (idempotent); keeper re-emits ACK. Callers can retry via a different adapter.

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

## Monorepo Layout

| Package | Description | Link |
|---------|-------------|------|
| `packages/contracts` | Core Router, adapters (CCIP, LayerZero, Wormhole), message library | [README](./packages/contracts/README.md) |
| `packages/keeper` | Off-chain keeper daemon (observe, finalize, sign, relay ACKs) | [README](./packages/keeper/README.md) |
| `packages/app` | Demo frontend (connect wallet, send cross-chain messages, track status) | [README](./packages/app/README.md) |

## Quickstart

### Prerequisites

- Foundry (forge, cast, anvil)
- Node.js and pnpm
- Solidity 0.8.24+

### Build and Test

```bash
# Install dependencies
pnpm install

# Test smart contracts
forge test --root packages/contracts

# Test keeper service
pnpm --filter @bridgerton/keeper test

# Build demo app
pnpm --filter @bridgerton/app build
```

### Run the Demo E2E

```bash
bash scripts/e2e-local.sh
```

Starts two local Anvil chains (31337, 31338), deploys Router and adapters to both, runs the relay bridge, boots the real keeper, and asserts message delivery → execution → acknowledgment.

### Fork Tests

Fork tests validate adapters against live bridge endpoints. Requires `.env` with `MAINNET_RPC` and `BASE_MAINNET_RPC`:

```bash
cd packages/contracts
set -a; . ../../.env; set +a
forge test --match-path 'test/fork/*' -vv
```

## Message Lifecycle

1. **Sent** — Sender calls Router.send(adapter, receiver, payload). Router generates deterministic messageId, stores receipt, emits MessageSent, calls adapter.send().
2. **Delivered** — Adapter relays to destination Router.receive(). Router checks idempotency, executes receiver under try/catch, stores result (success + returnDataHash), emits MessageExecuted.
3. **Acknowledged** — Keeper observes MessageExecuted, applies finality policy, signs receipt, calls source Router.acknowledge(sig). Router verifies signature, transitions Sent → Acknowledged.

**Idempotency:** Same message ID retried via any adapter is rejected on destination (idempotent). Sender can retry with a different adapter. Destination is always idempotent.

## Documentation

| Doc | Purpose |
|-----|---------|
| [Architecture](./docs/architecture.md) | System overview, Router and adapter internals, message state machine, keeper pipeline. |
| [Design Decisions](./docs/design-decisions.md) | Why we chose Router-owns-protocol, off-chain ACKs, explicit adapter selection, and trade-offs. |
| [Security](./docs/security.md) | Idempotency guarantees, replay protection, reorg handling, signature verification. |
| [Extension Guide](./docs/extension-guide.md) | Add a new message adapter, onboard a new chain, scale the keeper, implement IBridgertonReceiver. |

## Scope: V1 vs. Future

| Feature | V1 | Future | Notes |
|---------|-------|--------|-------|
| **Messaging** | ✓ | — | Core send/receive/ack. |
| **Adapters** | 3 (CCIP, LZ, Wormhole) | N | Each adapter ~50–100 lines; no Router changes. |
| **Keeper** | Single trusted signer | Multi-sig quorum | Signature verification in Router can be upgraded; state machine unchanged. |
| **Receiver Interface** | IBridgertonReceiver | — | Stable across versions. |
| **Demo App** | ✓ | Enhanced UX | Status tracking works as-is. |
| **Multi-Keeper Quorum** | — | ✓ | Add threshold signature verification without Router redesign. |
| **Token Transfers** | — | ✓ | Separate token adapter layer; messaging core unchanged. |
| **Routing Policies** | — | ✓ | Wrapper contracts can implement failover, load-balancing, priority. |
| **Threshold Signatures** | — | ✓ | Router signature verification hook; no state machine changes. |

See [Design Decisions](./docs/design-decisions.md) for rationale on future directions.

## License

MIT
