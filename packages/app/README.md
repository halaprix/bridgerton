# @bridgerton/app

A minimal React demo for testing cross-chain message routing with the Bridgerton framework.

## What It Does

The demo allows users to:

1. Connect a wallet (MetaMask or other injected provider)
2. Select a source and destination chain
3. Send a message from one chain to another via an authorized Bridgerton adapter
4. Track the message's status as it progresses through the pipeline

Message statuses are fetched directly from the Router contracts:

- **Pending** — Message sent on source chain, awaiting delivery on destination.
- **Delivered** — Message received and executed on destination chain.
- **Acknowledged** — Keeper has signed and relayed the execution receipt back to the source chain.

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

- **SendForm** — UI for composing and sending a cross-chain message. Calls `router.sendMessage()` via the selected adapter.
- **MessageStatus** — Queries source and destination routers' `statusOf()` functions and displays the message lifecycle.
- **chains.ts** — Defines supported networks, router addresses, and viem chain configs.
- **routerAbi.ts** — ABI for Router.statusOf() calls and status label mapping.
