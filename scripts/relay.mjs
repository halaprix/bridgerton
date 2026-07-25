// Simulates one bridge: watches every configured chain's adapter for Relay events
// and delivers each message to the adapter on its destination chain.
//
// Configuration:
//   BRIDGE_NAME    - label used in logs (default "bridge")
//   BRIDGE_CONFIG  - JSON array: [{ "chainId": 31337, "rpc": "http://...", "adapter": "0x..." }, ...]
//   RELAYER_KEY    - private key authorized as the adapters' relayer
//
// Legacy two-chain env vars (RPC_A/RPC_B/ADAPTER_A/ADAPTER_B/CHAIN_ID_A/CHAIN_ID_B)
// are still honored when BRIDGE_CONFIG is not set.

// Hack: import viem from keeper package's node_modules via createRequire
import { createRequire } from 'module';
import { fileURLToPath } from 'url';
import path from 'path';

// Disable proxy for node fetch requests to local RPCs
delete process.env.HTTP_PROXY;
delete process.env.HTTPS_PROXY;
delete process.env.http_proxy;
delete process.env.https_proxy;

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const keeperRequire = createRequire(path.resolve(__dirname, '../packages/keeper/package.json'));

const viem = keeperRequire('viem');
const { createPublicClient, createWalletClient, http, parseAbiItem } = viem;
const { privateKeyToAccount } = keeperRequire('viem/accounts');

const bridgeName = process.env.BRIDGE_NAME || 'bridge';
const relayerKey = process.env.RELAYER_KEY || '0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80';

function legacyConfig() {
  return [
    {
      chainId: Number(process.env.CHAIN_ID_A || 31337),
      rpc: process.env.RPC_A || 'http://127.0.0.1:8545',
      adapter: process.env.ADAPTER_A || '0xe7f1725E7734CE288F8367e1Bb143E90bb3F0512',
    },
    {
      chainId: Number(process.env.CHAIN_ID_B || 31338),
      rpc: process.env.RPC_B || 'http://127.0.0.1:8546',
      adapter: process.env.ADAPTER_B || '0xe7f1725E7734CE288F8367e1Bb143E90bb3F0512',
    },
  ];
}

const config = process.env.BRIDGE_CONFIG ? JSON.parse(process.env.BRIDGE_CONFIG) : legacyConfig();
const account = privateKeyToAccount(relayerKey);

const relayEventAbi = parseAbiItem('event Relay(uint64 dstChainId, bytes encodedMessage)');
const relayInAbi = [
  {
    type: 'function',
    name: 'relayIn',
    inputs: [{ type: 'bytes', name: 'encodedMessage' }],
    outputs: [],
    stateMutability: 'nonpayable',
  },
];

const endpoints = config.map((entry) => ({
  ...entry,
  publicClient: createPublicClient({ transport: http(entry.rpc) }),
  walletClient: createWalletClient({ account, transport: http(entry.rpc) }),
  lastBlock: 0n,
}));
const byChainId = new Map(endpoints.map((e) => [e.chainId, e]));

async function pollEndpoint(source) {
  try {
    const latest = await source.publicClient.getBlockNumber();
    if (latest < source.lastBlock) return;

    const logs = await source.publicClient.getLogs({
      address: source.adapter,
      event: relayEventAbi,
      fromBlock: source.lastBlock,
      toBlock: latest,
    });
    source.lastBlock = latest + 1n;

    for (const log of logs) {
      const { dstChainId, encodedMessage } = log.args;
      const destination = byChainId.get(Number(dstChainId));
      console.log(`[${bridgeName}] Relay event on chain ${source.chainId} for dstChainId ${dstChainId}`);
      if (!destination) {
        console.log(`[${bridgeName}] No endpoint for chain ${dstChainId}, dropping`);
        continue;
      }
      const hash = await destination.walletClient.writeContract({
        address: destination.adapter,
        abi: relayInAbi,
        functionName: 'relayIn',
        args: [encodedMessage],
      });
      console.log(`[${bridgeName}] Relayed message to chain ${destination.chainId}, txHash: ${hash}`);
    }
  } catch (err) {
    console.error(`[${bridgeName}] Error polling chain ${source.chainId}:`, err.message || err);
  }
}

async function poll() {
  for (const endpoint of endpoints) {
    await pollEndpoint(endpoint);
  }
}

console.log(
  `[${bridgeName}] Bridge started across ${endpoints.length} chains: ` +
    endpoints.map((e) => `${e.chainId}@${e.adapter}`).join(', ')
);
setInterval(poll, 1000);
