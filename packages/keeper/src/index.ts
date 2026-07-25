import { createPublicClient, createWalletClient, http } from 'viem';
import { privateKeyToAccount } from 'viem/accounts';
import { routerAbi } from './abi.js';
import { sendAck, type AckWallet } from './ackSender.js';
import { createAckStrategy } from './ackStrategy.js';
import { loadConfig } from './config.js';
import { tick } from './pipeline.js';
import { ObservationQueue } from './queue.js';
import { signAck } from './signer.js';
import { verify, type VerifierClient } from './verifier.js';
import { createWatcher, type WatcherClient } from './watcher.js';

/** Entrypoint for starting the Bridgerton keeper daemon. */
const configPath = process.argv[2] ?? './config.example.json';
const cfg = loadConfig(configPath);
const account = privateKeyToAccount(cfg.keeper.privateKey);
const queue = new ObservationQueue();

const chainById = new Map(cfg.chains.map((c) => [c.chainId, c]));
const publicClients = new Map(cfg.chains.map((c) => [c.chainId, createPublicClient({ transport: http(c.rpc) })]));
const walletClients = new Map(
  cfg.chains.map((c) => [c.chainId, createWalletClient({ account, transport: http(c.rpc) })]),
);

// Every chain is watched as a potential destination; the source chain of each
// execution is read from the MessageExecuted event itself.
for (const chain of cfg.chains) {
  const watcher = createWatcher({
    client: publicClients.get(chain.chainId)! as unknown as WatcherClient,
    cfg: chain,
    pollIntervalMs: cfg.pollIntervalMs,
    onObservation: (o) => queue.push(o),
  });
  watcher.start();
}

const ackStrategy = createAckStrategy({
  keeper: cfg.keeper,
  ackTimeoutMs: cfg.ackTimeoutMs,
  submitAck: (srcChainId, r, sigs) => {
    const srcChain = chainById.get(srcChainId);
    if (!srcChain) {
      return Promise.reject(new Error(`Cannot acknowledge on unconfigured source chain ${srcChainId}`));
    }
    return sendAck(walletClients.get(srcChainId)! as unknown as AckWallet, srcChain.router, r, sigs);
  },
  readSourceStatus: async (srcChainId, messageId) => {
    const srcChain = chainById.get(srcChainId);
    if (!srcChain) throw new Error(`Unknown source chain ${srcChainId}`);
    const status = await publicClients.get(srcChainId)!.readContract({
      address: srcChain.router,
      abi: routerAbi,
      functionName: 'statusOf',
      args: [messageId],
    });
    return Number(status);
  },
  log: console.log,
});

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
        policyFor: (cid) => chainById.get(cid)!.finality,
      },
      verify: (o) => {
        const dstChain = chainById.get(o.dstChainId);
        if (!dstChain) return Promise.resolve(null);
        return verify(publicClients.get(o.dstChainId)! as unknown as VerifierClient, o, dstChain.router);
      },
      sign: (r) => signAck(r, account),
      sendAck: (o, r, sig) => ackStrategy.sendAck(o, r, sig),
      log: console.log,
    });
    if (res.acked > 0 || res.dropped > 0 || res.deferred > 0) {
      console.log(`[tick] acked=${res.acked} dropped=${res.dropped} deferred=${res.deferred}`);
    }
    await ackStrategy.tick();
  } catch (err) {
    console.error('[tick error]', err);
  }
}, cfg.pollIntervalMs);

console.log(
  `Bridgerton keeper started with ${cfg.chains.length} chains as ${cfg.keeper.role}. Key: ${account.address}`,
);
