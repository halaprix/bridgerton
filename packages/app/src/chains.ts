import { sepolia, baseSepolia } from 'viem/chains';
import { parseAdapters } from './quorum';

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

// Static lookups: Vite only exposes env vars it can see referenced literally.
const ADAPTER_ENV: Record<number, string | undefined> = {
  11155111: import.meta.env.VITE_ADAPTERS_11155111,
  84532: import.meta.env.VITE_ADAPTERS_84532,
};

/** Returns the named adapter addresses configured for a chain (VITE_ADAPTERS_<chainId> JSON). */
export function adaptersFor(chainId: number): Record<string, `0x${string}`> {
  return parseAdapters(ADAPTER_ENV[chainId]);
}

/** Finds a chain entry by id, falling back to the first configured chain. */
export function chainFor(chainId: number) {
  return CHAINS.find((c) => c.chainId === chainId) ?? CHAINS[0];
}
