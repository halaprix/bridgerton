import { routerAbi } from './abi.js';
import { createEventPoller, type EventPollerHandle } from './eventPoller.js';
import type { MessageStore } from './messageStore.js';
import type { AckTimeoutTracker } from './retry.js';
import type { ChainConfig } from './types.js';

const TRACKED_EVENT_NAMES = [
  'MessageDispatched',
  'MessageSent',
  'MessageRetried',
  'MessageAcknowledged',
  'MessageDeliveryProgress',
] as const;

const trackedEvents = routerAbi.filter(
  (item) => item.type === 'event' && (TRACKED_EVENT_NAMES as readonly string[]).includes(item.name),
);

/**
 * Minimal structural subset of viem PublicClient for multi-event log scanning.
 */
export interface SentWatcherClient {
  /** Fetches the current latest block number from the chain. */
  getBlockNumber(): Promise<bigint>;
  /** Fetches decoded event logs for a set of events on one address. */
  getLogs(args: {
    address: `0x${string}`;
    events: typeof trackedEvents;
    fromBlock: bigint;
    toBlock: bigint;
  }): Promise<Array<{ eventName: string; args: Record<string, unknown> }>>;
}

/**
 * Options for initializing a per-chain message lifecycle watcher.
 */
export interface SentWatcherOptions {
  /** Public client interface for querying the chain. */
  client: SentWatcherClient;
  /** Chain configuration being watched. */
  cfg: ChainConfig;
  /** Interval in milliseconds between polls. */
  pollIntervalMs: number;
  /** Store receiving message payloads, adapter usage, and delivery progress. */
  store: MessageStore;
  /** Tracker arming acknowledgment timeouts for messages dispatched on this chain. */
  tracker: AckTimeoutTracker;
  /** Injectable clock function, defaulting to Date.now. */
  now?: () => number;
}

/**
 * Watches one chain's router for the message lifecycle events that drive automatic
 * delivery failover.
 *
 * On the source side, MessageDispatched captures the exact encoded message (id-verified
 * before storage), MessageSent/MessageRetried record which adapters have been tried, and
 * MessageAcknowledged closes the record. On the destination side, MessageDeliveryProgress
 * tracks quorum votes. Every chain is watched uniformly; each event only occurs on the
 * side that emits it.
 */
export function createSentWatcher(opts: SentWatcherOptions): EventPollerHandle {
  const now = opts.now ?? Date.now;

  return createEventPoller({
    getBlockNumber: () => opts.client.getBlockNumber(),
    pollIntervalMs: opts.pollIntervalMs,
    async scan(fromBlock, toBlock) {
      const logs = await opts.client.getLogs({
        address: opts.cfg.router,
        events: trackedEvents,
        fromBlock,
        toBlock,
      });

      for (const log of logs) {
        const messageId = log.args.messageId as `0x${string}`;
        switch (log.eventName) {
          case 'MessageDispatched': {
            const accepted = opts.store.recordDispatched(messageId, log.args.message as `0x${string}`);
            if (accepted) {
              opts.tracker.recordSent(messageId, opts.cfg.chainId, now());
            } else {
              console.error(`[sentWatcher] Discarded dispatch ${messageId}: encoded message does not hash to id`);
            }
            break;
          }
          case 'MessageSent':
          case 'MessageRetried':
            opts.store.recordTriedVia(messageId, log.args.adapter as `0x${string}`);
            break;
          case 'MessageAcknowledged':
            opts.store.recordAcked(messageId);
            opts.tracker.recordAcked(messageId);
            break;
          case 'MessageDeliveryProgress':
            opts.store.recordDeliveryProgress(
              messageId,
              log.args.adapter as `0x${string}`,
              Number(log.args.count),
            );
            break;
        }
      }
    },
  });
}
