# Bridgerton

A lightweight, modular cross-chain messaging framework.

## Why Bridgerton

Bridgerton follows KISS principles: the Router owns the protocol, adapters are thin byte pipes, keepers sign acknowledgments, and minimal dependencies keep contracts small and auditable (Solady only on-chain). Every component has a single responsibility, audit scope is bounded, and the system is designed for composability over complexity.

**Status:** 0.2.0 — beta. Interfaces may change; do not use in production yet.

## Architecture at a Glance

- **Routers** — One per chain. Generate deterministic message IDs, count delivery quorum votes, enforce idempotency, store receipts, execute receivers, verify M-of-N keeper ACKs.
- **Adapters** — Pluggable transport layer. Move bytes across specific bridges (CCIP, LayerZero, Wormhole, future). Zero business logic; just glue and chain ID mapping.
- **Keepers** — Off-chain services. Observe `MessageExecuted` events on any number of chains, apply finality, co-sign receipts (aggregator collects an M-of-N signature quorum), relay ACKs back to source, and auto-retry stalled deliveries through alternate bridges.
- **Receivers** — User contracts. Implement `IBridgertonReceiver` to handle incoming messages idempotently.
- **Message Flow** — Sender calls Router.sendMessage with one adapter (1-of-1) or a set of adapters and a threshold M → each adapter relays the same bytes → destination Router executes the receiver once M distinct adapters have delivered → keepers sign → source acknowledges.
- **Bridge Quorum** — One logical message can fan out through up to 8 bridges; the destination executes only after M distinct allowed adapters delivered matching bytes. No single compromised bridge can forge a message (with `minQuorum ≥ 2`, none can execute anything alone).
- **Retry / Failover Semantics** — Retries re-transmit the same message ID and are permissionless: only the exact registered bytes can be replayed and the destination counts each adapter's vote once, so anyone (the keeper does it automatically) can route around a dead bridge to complete the quorum.

<!-- DIAGRAM: system-overview -->
```mermaid
flowchart LR
    subgraph SRC["Source chain"]
        Sender["Sender contract / EOA"] -->|"sendMessage(..., adapters[], M, fees[])"| RouterA["Router (source)"]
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
        RouterB -->|"executes once at M votes"| Receiver["IBridgertonReceiver"]
    end

    Keepers["Keepers (off-chain, M-of-N)"] -. "observe MessageExecuted" .-> RouterB
    Keepers -. "acknowledge(receipt, sigs[])" .-> RouterA
    Keepers -. "retryMessage() on stall" .-> RouterA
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

Starts three local Anvil chains (31337, 31338, 31339), deploys a Router and three adapters to each, runs three simulated bridges and three keepers (one aggregator + two followers, 2-of-3 ack quorum), then proves two scenarios end to end:

- **Scenario A** — a 2-of-2 quorum send across the hub (31337 → 31339) delivers with two bridge votes and is acknowledged with a 2-of-3 keeper multisig.
- **Scenario B** — one bridge is killed mid-flight; delivery stalls at 1/2 votes until the keeper auto-retries through the third bridge, quorum completes, and the source is acknowledged.

### Fork Tests

Fork tests validate adapters against live bridge endpoints. Requires `.env` with `MAINNET_RPC` and `BASE_MAINNET_RPC`:

```bash
cd packages/contracts
set -a; . ../../.env; set +a
forge test --match-path 'test/fork/*' -vv
```

## Message Lifecycle

1. **Sent** — Sender calls Router.sendMessage with one adapter (implicit 1-of-1 quorum) or `(adapters[], threshold, fees[])`. Router generates a deterministic messageId (the quorum threshold is hashed into it), emits MessageSent per adapter plus one MessageDispatched carrying the full encoded message, and forwards each adapter its fee.
2. **Delivering** — Each allowed adapter that relays the message to the destination Router contributes exactly one vote (`MessageDeliveryProgress`). Below the threshold nothing executes.
3. **Delivered** — At M votes the Router executes the receiver once under try/catch, stores the result (success + returnDataHash), and emits MessageExecuted. Votes arriving after execution are accepted silently.
4. **Acknowledged** — Keepers observe MessageExecuted, apply finality policy, and co-sign the receipt; the aggregator submits `acknowledge(receipt, signatures)` with exactly `ackThreshold` signatures (ascending signer order). Router verifies each signer is a keeper and transitions Sent → Acknowledged.

**Idempotency:** The same adapter delivering the same message ID twice is rejected; distinct adapters each vote once; execution happens exactly once. `retryMessage` is permissionless but can only replay bytes already registered as Sent — the keeper uses it to route around dead bridges, and the retry timer/quorum tracker ensure it stops once delivery or acknowledgment lands.

## Documentation

| Doc | Purpose |
|-----|---------|
| [Architecture](./docs/architecture.md) | System overview, Router and adapter internals, message state machine, keeper pipeline. |
| [Design Decisions](./docs/design-decisions.md) | Why we chose Router-owns-protocol, off-chain ACKs, explicit adapter selection, and trade-offs. |
| [Security](./docs/security.md) | Idempotency guarantees, replay protection, reorg handling, signature verification. |
| [Extension Guide](./docs/extension-guide.md) | Add a new message adapter, onboard a new chain, scale the keeper, implement IBridgertonReceiver. |

## Scope: 0.2 vs. Future

| Feature | 0.2 | Future | Notes |
|---------|-------|--------|-------|
| **Messaging** | ✓ | — | Core send/receive/ack. |
| **Adapters** | 3 (CCIP, LZ, Wormhole) | N | Each adapter ~50–100 lines; no Router changes — even the 0.2 quorum upgrade left them untouched. |
| **Bridge Quorum (M-of-N delivery)** | ✓ | — | One message via up to 8 bridges; destination executes at M distinct deliveries; owner-set `minQuorum` floor. |
| **Keeper** | M-of-N signature quorum | Threshold signatures (BLS/FROST) | Solo mode is a 1-of-1 set; aggregator/follower processes collect the quorum over HTTP. |
| **Delivery Failover** | Keeper auto-retry | Routing policies | Permissionless `retryMessage` + keeper timeout tracking re-route stalled messages through untried bridges. |
| **N-Chain Topologies** | ✓ | — | Hub-spoke or mesh; keepers route by the `srcChainId` carried in events. |
| **Receiver Interface** | IBridgertonReceiver | — | Stable across versions. |
| **Demo App** | Quorum UX | Enhanced UX | Multi-bridge select, delivery progress (x/n), manual retry. |
| **Token Transfers** | — | ✓ | Separate token adapter layer; messaging core unchanged. |
| **Routing Policies** | — | ✓ | Wrapper contracts can implement load-balancing, priority; failover exists via keeper retry. |
| **Aggregator HA** | — | ✓ | The single ack aggregator is a liveness (never safety) single point of failure; followers re-post signatures on timeout. |

See [Design Decisions](./docs/design-decisions.md) for rationale on future directions.

## License

MIT
