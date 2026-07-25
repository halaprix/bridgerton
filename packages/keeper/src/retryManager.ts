import type { MessageStore } from './messageStore.js';
import type { AckTimeoutTracker } from './retry.js';
import type { CrossChainMessage, RetryConfig } from './types.js';

/**
 * Dependencies injected into the retry manager.
 */
export interface RetryManagerDeps {
  /** Message index fed by the sent-watchers. */
  store: MessageStore;
  /** Timeout tracker armed by MessageDispatched events. */
  tracker: AckTimeoutTracker;
  /** Retry policy settings. */
  retry: RetryConfig;
  /** Returns the configured adapters for a chain (empty when the chain is unknown). */
  adaptersFor(chainId: number): Record<string, `0x${string}`>;
  /**
   * Health check and fee quote in one: calls estimateFee on the candidate adapter.
   * A rejection marks the adapter unhealthy and the next candidate is tried.
   */
  estimateFee(chainId: number, adapter: `0x${string}`, message: CrossChainMessage): Promise<bigint>;
  /** Submits retryMessage(message, adapter) with the quoted fee on the source chain. */
  submitRetry(
    chainId: number,
    message: CrossChainMessage,
    adapter: `0x${string}`,
    fee: bigint,
  ): Promise<`0x${string}`>;
  /** Injectable clock function, defaulting to Date.now. */
  now?: () => number;
  /** Optional logger for operational diagnostics. */
  log?: (msg: string) => void;
}

/**
 * Controller handle returned by `createRetryManager`.
 */
export interface RetryManager {
  /** Runs one retry pass over expired messages; returns how many retries were submitted. */
  retryTick(): Promise<number>;
}

/**
 * Drives automatic delivery failover: when a message sits unacknowledged past the retry
 * timeout and its destination quorum is not met, the manager re-transmits the exact
 * original bytes through an adapter that has not been tried yet.
 *
 * A message is skipped when it is already acknowledged, its quorum is met (delivery
 * succeeded; acknowledgment is the ack pipeline's job), its payload was never captured,
 * or the retry budget is exhausted.
 */
export function createRetryManager(deps: RetryManagerDeps): RetryManager {
  const now = deps.now ?? Date.now;

  async function retryMessage(messageId: `0x${string}`): Promise<boolean> {
    const record = deps.store.get(messageId);
    if (!record) return false; // payload unknown: nothing safe to retransmit
    if (record.acked) return false;
    if (record.deliveredCount >= record.quorum) return false;
    if (record.retriesAttempted >= deps.retry.maxRetriesPerMessage) {
      deps.log?.(`[retry] ${messageId}: retry budget exhausted (${record.retriesAttempted})`);
      return false;
    }

    const srcChainId = Number(record.message.srcChainId);
    const configured = Object.values(deps.adaptersFor(srcChainId)).map(
      (a) => a.toLowerCase() as `0x${string}`,
    );

    // Prefer adapters never tried, then fall back to the least-recently-tried ones
    // (adaptersTried preserves insertion order). Adapters that already delivered
    // on the destination have nothing left to contribute.
    const fresh = configured.filter(
      (a) => !record.adaptersTried.has(a) && !record.adaptersDelivered.has(a),
    );
    const fallback = [...record.adaptersTried].filter(
      (a) => configured.includes(a as `0x${string}`) && !record.adaptersDelivered.has(a),
    ) as `0x${string}`[];
    const candidates = [...fresh, ...fallback];

    if (candidates.length === 0) {
      deps.log?.(`[retry] ${messageId}: no candidate adapters on chain ${srcChainId}`);
      return false;
    }

    for (const adapter of candidates) {
      let fee: bigint;
      try {
        fee = await deps.estimateFee(srcChainId, adapter, record.message);
      } catch {
        deps.log?.(`[retry] ${messageId}: adapter ${adapter} failed fee quote, trying next`);
        continue;
      }

      try {
        const tx = await deps.submitRetry(srcChainId, record.message, adapter, fee);
        deps.store.recordTriedVia(messageId, adapter);
        deps.store.incrementRetries(messageId);
        deps.tracker.rearm(messageId, now());
        deps.log?.(`[retry] ${messageId}: retried via ${adapter}: ${tx}`);
        return true;
      } catch (err) {
        deps.log?.(
          `[retry] ${messageId}: submit via ${adapter} failed: ${err instanceof Error ? err.message : String(err)}`,
        );
        continue;
      }
    }
    return false;
  }

  return {
    async retryTick(): Promise<number> {
      const expired = deps.tracker.findExpired(now());
      let retried = 0;
      for (const record of expired) {
        if (await retryMessage(record.messageId)) {
          retried++;
        }
      }
      return retried;
    },
  };
}
