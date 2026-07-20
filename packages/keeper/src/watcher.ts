import { routerAbi } from './abi.js';
import type { ChainConfig, Observation } from './types.js';

/**
 * Minimal structural subset of viem PublicClient to keep watcher and tests dependency-free.
 */
export interface WatcherClient {
  /**
   * Fetches the current latest block number from the chain.
   */
  getBlockNumber(): Promise<bigint>;

  /**
   * Fetches event logs matching the specified parameters.
   */
  getLogs(args: {
    address: `0x${string}`;
    event: (typeof routerAbi)[number];
    fromBlock: bigint;
    toBlock: bigint;
  }): Promise<Array<{
    args: { messageId: `0x${string}`; success: boolean; returnDataHash: `0x${string}` };
    transactionHash: `0x${string}`;
    blockNumber: bigint;
  }>>;
}

/**
 * Options for initializing a destination chain watcher.
 */
export interface WatcherOptions {
  /** Public client interface for querying the chain. */
  client: WatcherClient;
  /** Destination chain configuration being watched. */
  cfg: ChainConfig;
  /** Paired source chain ID. */
  srcChainId: number;
  /** Interval in milliseconds between observation polls. */
  pollIntervalMs: number;
  /** Injectable clock function, defaulting to Date.now. */
  now?: () => number;
  /** Callback emitted for each observed MessageExecuted event. */
  onObservation: (o: Observation) => void;
}

/**
 * Controller handle returned by `createWatcher`.
 */
export interface WatcherHandle {
  /** Starts polling for observations. Idempotent if already started. */
  start(): void;
  /** Stops polling for observations. */
  stop(): void;
  /** Returns the last block number successfully scanned. */
  lastScannedBlock(): bigint;
}

const messageExecutedEvent = routerAbi.find(
  (item: (typeof routerAbi)[number]) => item.type === 'event' && item.name === 'MessageExecuted'
);

if (!messageExecutedEvent) {
  throw new Error('MessageExecuted event not found in routerAbi');
}

/**
 * Creates a watcher that periodically polls a destination chain for `MessageExecuted` events.
 *
 * @param opts - Watcher configuration options.
 * @returns Watcher handle with `start`, `stop`, and `lastScannedBlock` methods.
 */
export function createWatcher(opts: WatcherOptions): WatcherHandle {
  let intervalId: ReturnType<typeof setInterval> | null = null;
  let lastScanned: bigint | null = null;
  let isScanning = false;

  const now = opts.now ?? Date.now;

  async function tick(): Promise<void> {
    if (isScanning) return;
    isScanning = true;

    try {
      const latest = await opts.client.getBlockNumber();

      if (lastScanned === null) {
        lastScanned = latest;
        return;
      }

      if (latest <= lastScanned) {
        return;
      }

      const fromBlock = lastScanned + 1n;
      const toBlock = latest;

      const logs = await opts.client.getLogs({
        address: opts.cfg.router,
        event: messageExecutedEvent!,
        fromBlock,
        toBlock,
      });

      lastScanned = toBlock;

      for (const log of logs) {
        const observation: Observation = {
          srcChainId: opts.srcChainId,
          dstChainId: opts.cfg.chainId,
          messageId: log.args.messageId,
          success: log.args.success,
          returnDataHash: log.args.returnDataHash,
          txHash: log.transactionHash,
          blockNumber: log.blockNumber,
          observedAt: now(),
        };
        opts.onObservation(observation);
      }
    } catch (err) {
      console.error(err);
    } finally {
      isScanning = false;
    }
  }

  function start(): void {
    if (intervalId !== null) return;

    opts.client
      .getBlockNumber()
      .then((bn) => {
        if (lastScanned === null) {
          lastScanned = bn;
        }
      })
      .catch((err) => console.error(err));

    intervalId = setInterval(tick, opts.pollIntervalMs);
  }

  function stop(): void {
    if (intervalId !== null) {
      clearInterval(intervalId);
      intervalId = null;
    }
  }

  function lastScannedBlock(): bigint {
    return lastScanned ?? 0n;
  }

  return {
    start,
    stop,
    lastScannedBlock,
  };
}
