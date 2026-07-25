import { describe, it, expect, vi } from 'vitest';
import { MessageStore, computeMessageId, encodeMessage } from '../src/messageStore';
import { AckTimeoutTracker } from '../src/retry';
import { createRetryManager, type RetryManagerDeps } from '../src/retryManager';
import type { CrossChainMessage } from '../src/types';

const ADAPTER_1 = '0x00000000000000000000000000000000000000a1' as const;
const ADAPTER_2 = '0x00000000000000000000000000000000000000a2' as const;
const ADAPTER_3 = '0x00000000000000000000000000000000000000a3' as const;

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

function setup(overrides: Partial<RetryManagerDeps> = {}) {
  const store = new MessageStore();
  const tracker = new AckTimeoutTracker(1000);
  let currentTime = 0;

  store.recordDispatched(messageId, encodeMessage(message));
  tracker.recordSent(messageId, 31337, 0);
  store.recordTriedVia(messageId, ADAPTER_1);
  store.recordTriedVia(messageId, ADAPTER_2);
  store.recordDeliveryProgress(messageId, ADAPTER_1, 1); // 1 of 2: stalled

  const estimateFee = vi.fn().mockResolvedValue(100n);
  const submitRetry = vi.fn().mockResolvedValue('0xtxhash');

  const manager = createRetryManager({
    store,
    tracker,
    retry: { enabled: true, timeoutMs: 1000, maxRetriesPerMessage: 3 },
    adaptersFor: (chainId) =>
      chainId === 31337 ? { a1: ADAPTER_1, a2: ADAPTER_2, a3: ADAPTER_3 } : {},
    estimateFee,
    submitRetry,
    now: () => currentTime,
    ...overrides,
  });

  return {
    store,
    tracker,
    manager,
    estimateFee,
    submitRetry,
    setTime: (t: number) => {
      currentTime = t;
    },
  };
}

describe('retryManager', () => {
  it('retries a stalled message via an untried adapter after the timeout', async () => {
    const { manager, submitRetry, store, setTime } = setup();

    setTime(500);
    expect(await manager.retryTick()).toBe(0); // not expired yet

    setTime(1500);
    expect(await manager.retryTick()).toBe(1);
    expect(submitRetry).toHaveBeenCalledWith(31337, message, ADAPTER_3, 100n);
    expect(store.get(messageId)!.retriesAttempted).toBe(1);
    expect(store.get(messageId)!.adaptersTried.has(ADAPTER_3)).toBe(true);
  });

  it('rearms the timeout so an unresolved message is retried again later', async () => {
    const { manager, submitRetry, setTime } = setup();

    setTime(1500);
    await manager.retryTick();
    expect(submitRetry).toHaveBeenCalledTimes(1);

    // Immediately after: rearmed, not expired.
    expect(await manager.retryTick()).toBe(0);

    // A full timeout later: falls back to least-recently-tried adapters
    // (ADAPTER_1 already delivered, so ADAPTER_2 is next).
    setTime(3000);
    expect(await manager.retryTick()).toBe(1);
    expect(submitRetry).toHaveBeenCalledTimes(2);
    expect(submitRetry.mock.calls[1][2]).toBe(ADAPTER_2);
  });

  it('skips messages that are acked, quorum-met, or over the retry budget', async () => {
    const { manager, submitRetry, store, tracker, setTime } = setup();

    // Quorum met: delivery succeeded, nothing to retry.
    store.recordDeliveryProgress(messageId, ADAPTER_2, 2);
    setTime(1500);
    expect(await manager.retryTick()).toBe(0);

    // Acked: closed.
    store.recordAcked(messageId);
    tracker.rearm(messageId, 1500);
    setTime(3000);
    expect(await manager.retryTick()).toBe(0);
    expect(submitRetry).not.toHaveBeenCalled();
  });

  it('never retries a message whose payload was not captured', async () => {
    const store = new MessageStore();
    const tracker = new AckTimeoutTracker(1000);
    // Sent observed, but no MessageDispatched: payload unknown.
    tracker.recordSent(messageId, 31337, 0);

    const submitRetry = vi.fn();
    const manager = createRetryManager({
      store,
      tracker,
      retry: { enabled: true, timeoutMs: 1000, maxRetriesPerMessage: 3 },
      adaptersFor: () => ({ a1: ADAPTER_1 }),
      estimateFee: vi.fn().mockResolvedValue(0n),
      submitRetry,
      now: () => 5000,
    });

    expect(await manager.retryTick()).toBe(0);
    expect(submitRetry).not.toHaveBeenCalled();
  });

  it('stops after maxRetriesPerMessage', async () => {
    const { manager, submitRetry, setTime } = setup();

    for (let i = 1; i <= 5; i++) {
      setTime(i * 2000);
      await manager.retryTick();
    }
    expect(submitRetry).toHaveBeenCalledTimes(3);
  });

  it('falls through to the next candidate when an adapter fails its fee quote', async () => {
    const { manager, estimateFee, submitRetry, setTime } = setup();
    estimateFee.mockImplementation(async (_chainId: number, adapter: string) => {
      if (adapter === ADAPTER_3) throw new Error('adapter down');
      return 42n;
    });

    setTime(1500);
    expect(await manager.retryTick()).toBe(1);
    // ADAPTER_3 (fresh) failed its health check; fallback pool starts at ADAPTER_1,
    // but ADAPTER_1 already delivered, so ADAPTER_2 is the next viable candidate.
    expect(submitRetry).toHaveBeenCalledWith(31337, message, ADAPTER_2, 42n);
  });
});
