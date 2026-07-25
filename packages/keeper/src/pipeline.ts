import { isFinal } from './finality.js';
import type { ObservationQueue } from './queue.js';
import type { AckReceipt, ChainConfig, Observation } from './types.js';

/**
 * Dependencies injected into the pipeline execution step.
 */
export interface PipelineDeps {
  /** Queue buffering observed message outcomes. */
  queue: ObservationQueue;
  /** Finality provider interface for block numbers and chain policies. */
  finality: {
    /** Gets the latest block number for a chain. */
    latestBlock(chainId: number): Promise<bigint>;
    /** Gets the finalized block number for a chain. */
    finalizedBlock(chainId: number): Promise<bigint>;
    /** Gets the finality policy for a chain. */
    policyFor(chainId: number): ChainConfig['finality'];
  };
  /** Verifies an observation against on-chain router state. */
  verify(o: Observation): Promise<AckReceipt | null>;
  /** Signs an acknowledgment receipt using the keeper private key. */
  sign(r: AckReceipt): Promise<`0x${string}`>;
  /** Transmits a signed acknowledgment receipt toward the source router identified by the observation. */
  sendAck(o: Observation, r: AckReceipt, sig: `0x${string}`): Promise<`0x${string}`>;
  /** Optional logger for operational diagnostic messages. */
  log?: (msg: string) => void;
}

/**
 * Executes one pipeline processing tick over all currently queued observations.
 *
 * @remarks
 * For each queued observation:
 * 1. Evaluates finality using destination chain block numbers. If not final, requeues observation (deferred++).
 * 2. Re-verifies state on destination router. If invalid/reorged, drops observation (dropped++).
 * 3. Signs acknowledgment receipt.
 * 4. Transmits signed acknowledgment to source router.
 * Any errors during sign or sendAck cause the observation to be requeued (deferred++).
 *
 * @param deps - Injected pipeline dependencies.
 * @returns Summary count of acked, dropped, and deferred observations in this tick.
 */
export async function tick(deps: PipelineDeps): Promise<{ acked: number; dropped: number; deferred: number }> {
  let acked = 0;
  let dropped = 0;
  let deferred = 0;

  const observations = deps.queue.pull(() => true);
  const chainStateCache = new Map<
    number,
    { latestBlock: bigint; finalizedBlock: bigint; policy: ChainConfig['finality'] }
  >();

  for (const o of observations) {
    let state = chainStateCache.get(o.dstChainId);
    if (!state) {
      const [latestBlock, finalizedBlock] = await Promise.all([
        deps.finality.latestBlock(o.dstChainId),
        deps.finality.finalizedBlock(o.dstChainId),
      ]);
      const policy = deps.finality.policyFor(o.dstChainId);
      state = { latestBlock, finalizedBlock, policy };
      chainStateCache.set(o.dstChainId, state);
    }

    if (!isFinal(o, state.latestBlock, state.finalizedBlock, state.policy)) {
      deps.queue.requeue(o);
      deferred++;
      continue;
    }

    const receipt = await deps.verify(o);
    if (receipt === null) {
      dropped++;
      deps.log?.(`Verification failed for message ${o.messageId} (possible reorg)`);
      continue;
    }

    try {
      const signature = await deps.sign(receipt);
      await deps.sendAck(o, receipt, signature);
      acked++;
    } catch (err) {
      deps.queue.requeue(o);
      deferred++;
      deps.log?.(
        `Failed to sign/send ack for message ${o.messageId}: ${err instanceof Error ? err.message : String(err)}`,
      );
    }
  }

  return { acked, dropped, deferred };
}
