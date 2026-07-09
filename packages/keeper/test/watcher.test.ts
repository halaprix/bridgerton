import { describe, it, expect, vi, beforeEach, afterEach } from 'vitest';
import { createWatcher, WatcherClient } from '../src/watcher';
import { ChainConfig, Observation } from '../src/types';
import { routerAbi } from '../src/abi';

describe('createWatcher', () => {
  const mockConfig: ChainConfig = {
    chainId: 84532,
    name: 'base-sepolia',
    rpc: 'https://rpc.base-sepolia.org',
    router: '0x1111111111111111111111111111111111111111',
    finality: { type: 'finalized' },
  };

  const cannedLog = {
    args: {
      messageId: '0xabc1230000000000000000000000000000000000000000000000000000000000' as const,
      success: true,
      returnDataHash: '0xdef4560000000000000000000000000000000000000000000000000000000000' as const,
    },
    transactionHash: '0x789eee0000000000000000000000000000000000000000000000000000000000' as const,
    blockNumber: 105n,
  };

  const messageExecutedEvent = routerAbi.find(
    (item) => item.type === 'event' && item.name === 'MessageExecuted'
  )!;

  beforeEach(() => {
    vi.useFakeTimers();
  });

  afterEach(() => {
    vi.useRealTimers();
  });

  it('no scan before pollIntervalMs', async () => {
    const client: WatcherClient = {
      getBlockNumber: vi
        .fn()
        .mockResolvedValueOnce(100n) // start() baseline
        .mockResolvedValue(105n), // tick 1+
      getLogs: vi.fn().mockResolvedValue([]),
    };
    const onObservation = vi.fn();

    const watcher = createWatcher({
      client,
      cfg: mockConfig,
      srcChainId: 11155111,
      pollIntervalMs: 5000,
      onObservation,
    });

    watcher.start();

    // Advance 4999ms - getLogs should not have been called
    await vi.advanceTimersByTimeAsync(4999);
    expect(client.getLogs).not.toHaveBeenCalled();

    // Advance to 5000ms - first tick fires and scans
    await vi.advanceTimersByTimeAsync(1);
    expect(client.getLogs).toHaveBeenCalledTimes(1);

    watcher.stop();
  });

  it('maps observation fields exactly from a canned log', async () => {
    const client: WatcherClient = {
      getBlockNumber: vi.fn().mockResolvedValueOnce(100n).mockResolvedValueOnce(105n),
      getLogs: vi.fn().mockResolvedValue([cannedLog]),
    };
    const observations: Observation[] = [];
    const nowMock = () => 1700000000000;

    const watcher = createWatcher({
      client,
      cfg: mockConfig,
      srcChainId: 11155111,
      pollIntervalMs: 1000,
      now: nowMock,
      onObservation: (o) => observations.push(o),
    });

    watcher.start();
    await vi.advanceTimersByTimeAsync(1000);

    expect(client.getLogs).toHaveBeenCalledWith({
      address: mockConfig.router,
      event: messageExecutedEvent,
      fromBlock: 101n,
      toBlock: 105n,
    });

    expect(observations).toHaveLength(1);
    expect(observations[0]).toEqual({
      srcChainId: 11155111,
      dstChainId: 84532,
      messageId: cannedLog.args.messageId,
      success: cannedLog.args.success,
      returnDataHash: cannedLog.args.returnDataHash,
      txHash: cannedLog.transactionHash,
      blockNumber: cannedLog.blockNumber,
      observedAt: 1700000000000,
    });

    expect(watcher.lastScannedBlock()).toBe(105n);
    watcher.stop();
  });

  it('second tick scans fromBlock = previous toBlock + 1', async () => {
    const client: WatcherClient = {
      getBlockNumber: vi
        .fn()
        .mockResolvedValueOnce(100n) // start() baseline
        .mockResolvedValueOnce(105n) // tick 1
        .mockResolvedValueOnce(110n), // tick 2
      getLogs: vi.fn().mockResolvedValue([]),
    };

    const watcher = createWatcher({
      client,
      cfg: mockConfig,
      srcChainId: 11155111,
      pollIntervalMs: 1000,
      onObservation: () => {},
    });

    watcher.start();

    // Tick 1
    await vi.advanceTimersByTimeAsync(1000);
    expect(client.getLogs).toHaveBeenNthCalledWith(1, {
      address: mockConfig.router,
      event: messageExecutedEvent,
      fromBlock: 101n,
      toBlock: 105n,
    });
    expect(watcher.lastScannedBlock()).toBe(105n);

    // Tick 2
    await vi.advanceTimersByTimeAsync(1000);
    expect(client.getLogs).toHaveBeenNthCalledWith(2, {
      address: mockConfig.router,
      event: messageExecutedEvent,
      fromBlock: 106n,
      toBlock: 110n,
    });
    expect(watcher.lastScannedBlock()).toBe(110n);

    watcher.stop();
  });

  it('getLogs rejection does not stop subsequent ticks', async () => {
    const consoleErrorSpy = vi.spyOn(console, 'error').mockImplementation(() => {});

    const client: WatcherClient = {
      getBlockNumber: vi
        .fn()
        .mockResolvedValueOnce(100n) // start() baseline
        .mockResolvedValueOnce(105n) // tick 1
        .mockResolvedValueOnce(110n), // tick 2
      getLogs: vi
        .fn()
        .mockRejectedValueOnce(new Error('RPC node failed'))
        .mockResolvedValueOnce([]),
    };

    const watcher = createWatcher({
      client,
      cfg: mockConfig,
      srcChainId: 11155111,
      pollIntervalMs: 1000,
      onObservation: () => {},
    });

    watcher.start();

    // Tick 1 (fails)
    await vi.advanceTimersByTimeAsync(1000);
    expect(consoleErrorSpy).toHaveBeenCalled();

    // Tick 2 (succeeds)
    await vi.advanceTimersByTimeAsync(1000);
    expect(client.getLogs).toHaveBeenCalledTimes(2);

    consoleErrorSpy.mockRestore();
    watcher.stop();
  });

  it('stop() halts polling', async () => {
    const client: WatcherClient = {
      getBlockNumber: vi
        .fn()
        .mockResolvedValueOnce(100n) // start() baseline
        .mockResolvedValue(105n), // tick 1+
      getLogs: vi.fn().mockResolvedValue([]),
    };

    const watcher = createWatcher({
      client,
      cfg: mockConfig,
      srcChainId: 11155111,
      pollIntervalMs: 1000,
      onObservation: () => {},
    });

    watcher.start();
    await vi.advanceTimersByTimeAsync(1000);
    expect(client.getLogs).toHaveBeenCalledTimes(1);

    watcher.stop();

    await vi.advanceTimersByTimeAsync(3000);
    expect(client.getLogs).toHaveBeenCalledTimes(1);
  });

  it('watcher resume: start -> tick with logs -> stop -> start again does NOT rescan already scanned blocks', async () => {
    // Test: getLogs fromBlock strictly increases across restart of the SAME watcher instance
    const client: WatcherClient = {
      getBlockNumber: vi
        .fn()
        .mockResolvedValueOnce(100n) // start() first async call
        .mockResolvedValueOnce(105n) // tick 1 after first start
        .mockResolvedValueOnce(110n) // start() second async call (after resume)
        .mockResolvedValueOnce(110n), // tick 1 after second start
      getLogs: vi
        .fn()
        .mockResolvedValueOnce([cannedLog]) // tick 1 logs
        .mockResolvedValueOnce([]), // tick after resume
    };

    const observations: Observation[] = [];
    const watcher = createWatcher({
      client,
      cfg: mockConfig,
      srcChainId: 11155111,
      pollIntervalMs: 1000,
      onObservation: (o) => observations.push(o),
    });

    // First start -> tick
    watcher.start();
    await vi.advanceTimersByTimeAsync(1000);
    expect(client.getLogs).toHaveBeenNthCalledWith(1, {
      address: mockConfig.router,
      event: messageExecutedEvent,
      fromBlock: 101n,
      toBlock: 105n,
    });
    expect(watcher.lastScannedBlock()).toBe(105n);

    // Stop
    watcher.stop();

    // Resume and tick
    watcher.start();
    await vi.advanceTimersByTimeAsync(1000);
    expect(client.getLogs).toHaveBeenNthCalledWith(2, {
      address: mockConfig.router,
      event: messageExecutedEvent,
      fromBlock: 106n, // Continues from 105 + 1, NOT from 100
      toBlock: 110n,
    });
    expect(watcher.lastScannedBlock()).toBe(110n);
    expect(observations).toHaveLength(1); // Only the first tick's log
  });
});
