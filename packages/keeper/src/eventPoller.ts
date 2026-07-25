/**
 * Options for the generic block-range event poller.
 */
export interface EventPollerOptions {
  /** Fetches the current latest block number from the chain. */
  getBlockNumber(): Promise<bigint>;
  /** Scans the inclusive block range for events; called once per new range. */
  scan(fromBlock: bigint, toBlock: bigint): Promise<void>;
  /** Interval in milliseconds between polls. */
  pollIntervalMs: number;
}

/**
 * Controller handle returned by `createEventPoller`.
 */
export interface EventPollerHandle {
  /** Starts polling. Idempotent if already started. */
  start(): void;
  /** Stops polling. */
  stop(): void;
  /** Returns the last block number successfully scanned. */
  lastScannedBlock(): bigint;
}

/**
 * Generic incremental block-range poller.
 *
 * Establishes a baseline at start (so historical blocks are not rescanned), then on each
 * interval scans (lastScanned+1 .. latest) exactly once. Overlapping ticks are skipped;
 * scan errors are logged and the range is retried on the next tick.
 */
export function createEventPoller(opts: EventPollerOptions): EventPollerHandle {
  let intervalId: ReturnType<typeof setInterval> | null = null;
  let lastScanned: bigint | null = null;
  let isScanning = false;

  async function tick(): Promise<void> {
    if (isScanning) return;
    isScanning = true;

    try {
      const latest = await opts.getBlockNumber();

      if (lastScanned === null) {
        lastScanned = latest;
        return;
      }

      if (latest <= lastScanned) {
        return;
      }

      const fromBlock = lastScanned + 1n;
      const toBlock = latest;

      await opts.scan(fromBlock, toBlock);

      lastScanned = toBlock;
    } catch (err) {
      console.error(err);
    } finally {
      isScanning = false;
    }
  }

  function start(): void {
    if (intervalId !== null) return;

    opts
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
