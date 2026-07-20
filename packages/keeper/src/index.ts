import { createPublicClient, createWalletClient, http } from 'viem';
import { privateKeyToAccount } from 'viem/accounts';
import { sendAck, type AckWallet } from './ackSender.js';
import { loadConfig } from './config.js';
import { tick } from './pipeline.js';
import { ObservationQueue } from './queue.js';
import { signAck } from './signer.js';
import { verify, type VerifierClient } from './verifier.js';
import { createWatcher, type WatcherClient } from './watcher.js';

/** Entrypoint for starting the Bridgerton keeper daemon. */
const configPath = process.argv[2] ?? './config.example.json';
const cfg = loadConfig(configPath);
const account = privateKeyToAccount(cfg.keeperPrivateKey);
const queue = new ObservationQueue();

const publicClients = new Map(cfg.chains.map((c) => [c.chainId, createPublicClient({ transport: http(c.rpc) })]));
const walletClients = new Map(
  cfg.chains.map((c) => [c.chainId, createWalletClient({ account, transport: http(c.rpc) })]),
);

for (const chain of cfg.chains) {
  const otherChain = cfg.chains.find((c) => c.chainId !== chain.chainId) ?? chain;
  const watcher = createWatcher({
    client: publicClients.get(chain.chainId)! as unknown as WatcherClient,
    cfg: chain,
    srcChainId: otherChain.chainId,
    pollIntervalMs: cfg.pollIntervalMs,
    onObservation: (o) => queue.push(o),
  });
  watcher.start();
}

setInterval(async () => {
  try {
    const res = await tick({
      queue,
      finality: {
        latestBlock: (cid) => publicClients.get(cid)!.getBlockNumber(),
        finalizedBlock: async (cid) => {
          try {
            const b = await publicClients.get(cid)!.getBlock({ blockTag: 'finalized' });
            return b.number ?? (await publicClients.get(cid)!.getBlockNumber());
          } catch {
            return publicClients.get(cid)!.getBlockNumber();
          }
        },
        policyFor: (cid) => cfg.chains.find((c) => c.chainId === cid)!.finality,
      },
      verify: (o) =>
        verify(
          publicClients.get(o.dstChainId)! as unknown as VerifierClient,
          o,
          cfg.chains.find((c) => c.chainId === o.dstChainId)!.router,
        ),
      sign: (r) => signAck(r, account),
      sendAck: (r, sig) => {
        const srcChain = cfg.chains.find((c) => c.chainId !== Number(r.dstChainId)) ?? cfg.chains[0];
        return sendAck(walletClients.get(srcChain.chainId)! as unknown as AckWallet, srcChain.router, r, sig);
      },
      log: console.log,
    });
    if (res.acked > 0 || res.dropped > 0 || res.deferred > 0) {
      console.log(`[tick] acked=${res.acked} dropped=${res.dropped} deferred=${res.deferred}`);
    }
  } catch (err) {
    console.error('[tick error]', err);
  }
}, cfg.pollIntervalMs);

console.log(`Bridgerton keeper started with ${cfg.chains.length} chains. Key: ${account.address}`);
