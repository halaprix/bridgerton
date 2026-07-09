import { describe, it, expect } from 'vitest';
import { ObservationQueue } from '../src/queue';
import { Observation } from '../src/types';

describe('ObservationQueue', () => {
  const obs1: Observation = {
    srcChainId: 11155111,
    dstChainId: 84532,
    messageId: '0x1111111111111111111111111111111111111111111111111111111111111111',
    success: true,
    returnDataHash: '0x0000000000000000000000000000000000000000000000000000000000000000',
    txHash: '0xa1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1',
    blockNumber: 100n,
    observedAt: 1000,
  };

  const obs2: Observation = {
    srcChainId: 11155111,
    dstChainId: 84532,
    messageId: '0x2222222222222222222222222222222222222222222222222222222222222222',
    success: false,
    returnDataHash: '0x0000000000000000000000000000000000000000000000000000000000000000',
    txHash: '0xa2a2a2a2a2a2a2a2a2a2a2a2a2a2a2a2a2a2a2a2a2a2a2a2a2a2a2a2a2a2a2a2',
    blockNumber: 101n,
    observedAt: 1001,
  };

  const obs3: Observation = {
    srcChainId: 11155111,
    dstChainId: 84532,
    messageId: '0x3333333333333333333333333333333333333333333333333333333333333333',
    success: true,
    returnDataHash: '0x0000000000000000000000000000000000000000000000000000000000000000',
    txHash: '0xa3a3a3a3a3a3a3a3a3a3a3a3a3a3a3a3a3a3a3a3a3a3a3a3a3a3a3a3a3a3a3a3',
    blockNumber: 102n,
    observedAt: 1002,
  };

  it('dedup returns false and does not grow size', () => {
    const queue = new ObservationQueue();
    expect(queue.size()).toBe(0);

    expect(queue.push(obs1)).toBe(true);
    expect(queue.size()).toBe(1);

    expect(queue.push(obs1)).toBe(false);
    expect(queue.size()).toBe(1);
  });

  it('preserves FIFO order when pulling all items', () => {
    const queue = new ObservationQueue();
    queue.push(obs1);
    queue.push(obs2);
    queue.push(obs3);
    expect(queue.size()).toBe(3);

    const pulled = queue.pull(() => true);
    expect(pulled).toEqual([obs1, obs2, obs3]);
    expect(queue.size()).toBe(0);
  });

  it('pull filters by isReady and removes only pulled items', () => {
    const queue = new ObservationQueue();
    queue.push(obs1);
    queue.push(obs2);
    queue.push(obs3);

    const pulled = queue.pull((o) => o.messageId === obs2.messageId);
    expect(pulled).toEqual([obs2]);
    expect(queue.size()).toBe(2);

    const remaining = queue.pull(() => true);
    expect(remaining).toEqual([obs1, obs3]);
    expect(queue.size()).toBe(0);
  });

  it('requeue puts item back retrievable later without tripping dedup', () => {
    const queue = new ObservationQueue();
    queue.push(obs1);
    const pulled = queue.pull(() => true);
    expect(pulled).toEqual([obs1]);
    expect(queue.size()).toBe(0);

    queue.requeue(obs1);
    expect(queue.size()).toBe(1);

    // Pushing obs1 again via push should still fail dedup
    expect(queue.push(obs1)).toBe(false);
    expect(queue.size()).toBe(1);

    const pulledAgain = queue.pull(() => true);
    expect(pulledAgain).toEqual([obs1]);
    expect(queue.size()).toBe(0);
  });

  it('dedup is lifetime: push A, pull A, push A (same messageId) => rejected', () => {
    // Test: deduplication is across the lifetime of the queue, not just current queued state
    const queue = new ObservationQueue();

    // Push obs1 (succeeds)
    expect(queue.push(obs1)).toBe(true);
    expect(queue.size()).toBe(1);

    // Pull obs1
    const pulled = queue.pull(() => true);
    expect(pulled).toEqual([obs1]);
    expect(queue.size()).toBe(0);

    // Try to push obs1 again with same messageId (should fail dedup)
    expect(queue.push(obs1)).toBe(false);
    expect(queue.size()).toBe(0);
  });

  it('requeue after pull works and preserves observation data', () => {
    // Test: requeue preserves the observation data and allows it to be pulled again
    const queue = new ObservationQueue();

    queue.push(obs1);
    const pulled = queue.pull(() => true);
    expect(pulled[0]).toEqual(obs1);
    expect(queue.size()).toBe(0);

    // Requeue the pulled observation
    queue.requeue(obs1);
    expect(queue.size()).toBe(1);

    // Pull it again and verify it's identical
    const requeuedPulled = queue.pull(() => true);
    expect(requeuedPulled).toHaveLength(1);
    expect(requeuedPulled[0]).toEqual(obs1);
    expect(queue.size()).toBe(0);
  });
});
