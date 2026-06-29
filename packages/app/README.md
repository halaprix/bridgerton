# Bridgerton Demo App

A minimal React demo for cross-chain messaging using the Bridgerton framework.

## Features

- **Wallet Connection**: Connect an injected wallet (MetaMask, etc.) to the demo
- **Multi-Chain Support**: Interact with Sepolia and Base Sepolia testnets
- **Message Sending**: Send cross-chain messages and watch their status transition
- **Status Tracking**: View message delivery status (Pending → Delivered → Acknowledged)

## Environment Variables

Configure router and adapter addresses for each network:

| Variable | Purpose | Example |
|----------|---------|---------|
| `VITE_ROUTER_11155111` | Router contract on Sepolia | `0x...` |
| `VITE_ROUTER_84532` | Router contract on Base Sepolia | `0x...` |
| `VITE_ADAPTERS_11155111` | JSON map of adapter name → address on Sepolia | `{"unichain": "0x..."}` |
| `VITE_ADAPTERS_84532` | JSON map of adapter name → address on Base Sepolia | `{"unichain": "0x..."}` |

## Development

```bash
pnpm install
pnpm --filter @bridgerton/app dev
```

## Build

```bash
pnpm --filter @bridgerton/app build
```

## Preview

```bash
pnpm --filter @bridgerton/app preview
```
