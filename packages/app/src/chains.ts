import { sepolia, baseSepolia } from 'viem/chains';

export const CHAINS = [
  {
    chain: sepolia,
    chainId: 11155111,
    name: 'Sepolia',
    router: (import.meta.env.VITE_ROUTER_11155111 ?? '0x0000000000000000000000000000000000000000') as `0x${string}`
  },
  {
    chain: baseSepolia,
    chainId: 84532,
    name: 'Base Sepolia',
    router: (import.meta.env.VITE_ROUTER_84532 ?? '0x0000000000000000000000000000000000000000') as `0x${string}`
  },
] as const;
