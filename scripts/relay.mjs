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

// Environment variables or defaults
const rpcA = process.env.RPC_A || 'http://127.0.0.1:8545';
const rpcB = process.env.RPC_B || 'http://127.0.0.1:8546';
const adapterA = process.env.ADAPTER_A || '0xe7f1725E7734CE288F8367e1Bb143E90bb3F0512';
const adapterB = process.env.ADAPTER_B || '0xe7f1725E7734CE288F8367e1Bb143E90bb3F0512';
const relayerKey = process.env.RELAYER_KEY || '0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80';
const chainIdA = Number(process.env.CHAIN_ID_A || 31337);
const chainIdB = Number(process.env.CHAIN_ID_B || 31338);

const account = privateKeyToAccount(relayerKey);

const clientA = createPublicClient({ transport: http(rpcA) });
const clientB = createPublicClient({ transport: http(rpcB) });

const walletA = createWalletClient({ account, transport: http(rpcA) });
const walletB = createWalletClient({ account, transport: http(rpcB) });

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

let lastBlockA = 0n;
let lastBlockB = 0n;

async function poll() {
  try {
    const latestA = await clientA.getBlockNumber();
    if (latestA >= lastBlockA) {
      const logsA = await clientA.getLogs({
        address: adapterA,
        event: relayEventAbi,
        fromBlock: lastBlockA,
        toBlock: latestA,
      });
      lastBlockA = latestA + 1n;

      for (const log of logsA) {
        const { dstChainId, encodedMessage } = log.args;
        console.log(`[relay] Relay event detected on Chain A for dstChainId ${dstChainId}`);
        if (Number(dstChainId) === chainIdB) {
          const hash = await walletB.writeContract({
            address: adapterB,
            abi: relayInAbi,
            functionName: 'relayIn',
            args: [encodedMessage],
          });
          console.log(`[relay] Relayed message to Chain B (adapterB), txHash: ${hash}`);
        }
      }
    }
  } catch (err) {
    console.error('[relay] Error polling Chain A:', err.message || err);
  }

  try {
    const latestB = await clientB.getBlockNumber();
    if (latestB >= lastBlockB) {
      const logsB = await clientB.getLogs({
        address: adapterB,
        event: relayEventAbi,
        fromBlock: lastBlockB,
        toBlock: latestB,
      });
      lastBlockB = latestB + 1n;

      for (const log of logsB) {
        const { dstChainId, encodedMessage } = log.args;
        console.log(`[relay] Relay event detected on Chain B for dstChainId ${dstChainId}`);
        if (Number(dstChainId) === chainIdA) {
          const hash = await walletA.writeContract({
            address: adapterA,
            abi: relayInAbi,
            functionName: 'relayIn',
            args: [encodedMessage],
          });
          console.log(`[relay] Relayed message to Chain A (adapterA), txHash: ${hash}`);
        }
      }
    }
  } catch (err) {
    console.error('[relay] Error polling Chain B:', err.message || err);
  }
}

console.log(`[relay] Relay bridge started. Listening to ${adapterA} (Chain A) & ${adapterB} (Chain B)...`);
setInterval(poll, 1000);
