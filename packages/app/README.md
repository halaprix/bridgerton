# @bridgerton/app

A minimal React demo for testing cross-chain message routing with the Bridgerton framework.

## What It Does

The demo allows users to:

1. Connect a wallet (MetaMask or other injected provider)
2. Select a source and destination chain
3. Send a message through one or more authorized Bridgerton adapters with an M-of-N delivery quorum
4. Track the message's status — including per-bridge delivery progress — as it moves through the pipeline
5. Manually retry a stalled message through an unused bridge

Message statuses are fetched directly from the Router contracts:

- **Pending** — Message sent on source chain, awaiting delivery on destination.
- **Delivering (x/n)** — Bridge deliveries are accumulating below the quorum threshold (`deliveryCountOf`).
- **Delivered** — Quorum met; message executed on destination chain.
- **Acknowledged** — Keepers have signed and relayed the execution receipt back to the source chain.

The status component queries both source and destination routers every 5 seconds to reflect the message lifecycle in real-time.

## Environment Variables

Configure router and adapter addresses for each supported network. Create a `.env.local` file:

| Variable | Purpose | Example |
|----------|---------|---------|
| `VITE_ROUTER_11155111` | Router contract on Sepolia | `0x...` |
| `VITE_ROUTER_84532` | Router contract on Base Sepolia | `0x...` |
| `VITE_ADAPTERS_11155111` | JSON map of adapter name → address on Sepolia | `{"ccip":"0x...","layerzero":"0x..."}` |
| `VITE_ADAPTERS_84532` | JSON map of adapter name → address on Base Sepolia | `{"ccip":"0x...","layerzero":"0x..."}` |

## Development

```bash
pnpm install
pnpm --filter @bridgerton/app dev
```

Runs the app on http://localhost:5173 with hot module reloading.

## Build

```bash
pnpm --filter @bridgerton/app build
```

## Preview

```bash
pnpm --filter @bridgerton/app preview
```

## Architecture

- **SendForm** — UI for composing and sending a cross-chain message. Multi-selects bridges, clamps the quorum threshold, batches per-adapter `estimateFee` quotes, and calls the quorum `sendMessage` overload with explicit `fees[]`.
- **MessageStatus** — Queries `statusOf()` on both routers plus `deliveryCountOf()` on the destination; display precedence lives in pure `status.ts`.
- **RetryButton** — Appears while the source is Sent and the quorum is unmet; retries via an unused bridge at its quoted fee (`retryMessage`).
- **chains.ts** — Defines supported networks, router addresses, adapter maps, and viem chain configs.
- **routerAbi.ts** — Router/adapter ABI fragments and status label mapping.
- **quorum.ts / status.ts** — Pure helpers (adapter parsing, threshold clamping, status derivation) covered by vitest.
