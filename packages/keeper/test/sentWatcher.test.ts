import { describe, it, expect, vi, beforeEach, afterEach } from 'vitest';
import { createSentWatcher, type SentWatcherClient } from '../src/sentWatcher';
import { MessageStore, computeMessageId, encodeMessage } from '../src/messageStore';
import { AckTimeoutTracker } from '../src/retry';
import type { ChainConfig, CrossChainMessage } from '../src/types';

const chainConfig: ChainConfig = {
  chainId: 31337,
  name: 'chain-a',
  rpc: 'http://127.0.0.1:8545',
  router: '0x1111111111111111111111111111111111111111',
  adapters: {},
  finality: { type: 'blocks', depth: 1 },
};

const message: CrossChainMessage = {
  srcChainId: 31337n,
  dstChainId: 31338n,
  sender: '0xf39Fd6e51aad88F6F4ce6aB8827279cffFb92266',
  receiver: '0x70997970C51812dc3A010C7d01b50e0d17dc79C8',
  nonce: 1n,
  quorum: 2,
  payload: '0xdeadbeef',
};
const messageId = computeMessageId(message);
const encoded = encodeMessage(message);

describe('createSentWatcher', () => {
  beforeEach(() => vi.useFakeTimers());
  afterEach(() => vi.useRealTimers());

  async function runOneScan(logs: Array<{ eventName: string; args: Record<string, unknown> }>) {
    const client: SentWatcherClient = {
      getBlockNumber: vi.fn().mockResolvedValueOnce(100n).mockResolvedValue(105n),
      getLogs: vi.fn().mockResolvedValue(logs),
    };
    const store = new MessageStore();
    const tracker = new AckTimeoutTracker(1000);
    const watcher = createSentWatcher({
      client,
      cfg: chainConfig,
      pollIntervalMs: 1000,
      store,
      tracker,
      now: () => 42,
    });

    watcher.start();
    await vi.advanceTimersByTimeAsync(1000);
    watcher.stop();
    return { store, tracker, client };
  }

  it('feeds the full message lifecycle into the store and tracker', async () => {
    const { store, tracker } = await runOneScan([
      { eventName: 'MessageDispatched', args: { messageId, quorum: 2, message: encoded } },
      { eventName: 'MessageSent', args: { messageId, adapter: '0x00000000000000000000000000000000000000A1' } },
      { eventName: 'MessageRetried', args: { messageId, adapter: '0x00000000000000000000000000000000000000A2' } },
      {
        eventName: 'MessageDeliveryProgress',
        args: { messageId, adapter: '0x00000000000000000000000000000000000000B1', count: 1, threshold: 2 },
      },
    ]);

    const record = store.get(messageId)!;
    expect(record.message).toEqual(message);
    expect([...record.adaptersTried]).toEqual([
      '0x00000000000000000000000000000000000000a1',
      '0x00000000000000000000000000000000000000a2',
    ]);
    expect(record.deliveredCount).toBe(1);
    expect(record.acked).toBe(false);

    // Dispatch armed the ack timeout at now()=42.
    expect(tracker.findExpired(42 + 1000)).toHaveLength(1);
  });

  it('marks messages acknowledged in both store and tracker', async () => {
    const { store, tracker } = await runOneScan([
      { eventName: 'MessageDispatched', args: { messageId, quorum: 2, message: encoded } },
      { eventName: 'MessageAcknowledged', args: { messageId, success: true } },
    ]);

    expect(store.get(messageId)!.acked).toBe(true);
    expect(tracker.findExpired(1_000_000)).toHaveLength(0);
  });

  it('discards dispatches whose bytes do not hash to the message id', async () => {
    const consoleErrorSpy = vi.spyOn(console, 'error').mockImplementation(() => {});
    const forgedId = '0x2222222222222222222222222222222222222222222222222222222222222222';

    const { store, tracker } = await runOneScan([
      { eventName: 'MessageDispatched', args: { messageId: forgedId, quorum: 2, message: encoded } },
    ]);

    expect(store.get(forgedId)).toBeUndefined();
    expect(tracker.findExpired(1_000_000)).toHaveLength(0);
    expect(consoleErrorSpy).toHaveBeenCalled();
    consoleErrorSpy.mockRestore();
  });
});
