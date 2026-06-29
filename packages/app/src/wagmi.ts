import { createConfig, http } from 'wagmi';
import { injected } from 'wagmi/connectors';
import { sepolia, baseSepolia } from 'viem/chains';

export const config = createConfig({
  chains: [sepolia, baseSepolia],
  connectors: [injected()],
  transports: {
    [sepolia.id]: http(),
    [baseSepolia.id]: http(),
  },
});
