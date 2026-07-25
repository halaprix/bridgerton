import { describe, it, expect } from 'vitest';
import { MessageStore, computeMessageId, decodeMessage, encodeMessage } from '../src/messageStore';
import type { CrossChainMessage } from '../src/types';

const message: CrossChainMessage = {
  srcChainId: 31337n,
  dstChainId: 31338n,
  sender: '0xf39Fd6e51aad88F6F4ce6aB8827279cffFb92266',
  receiver: '0x70997970C51812dc3A010C7d01b50e0d17dc79C8',
  nonce: 7n,
  quorum: 2,
  payload: '0xdeadbeef',
};

// Computed by forge from MessageLib.id/encode for the message above.
// If these break, the keeper's mirror of MessageLib drifted from the contracts;
// fix the mirror, never the constants.
const PINNED_ID = '0x503cc7df5802a542f1dd408db4233137fb802f2774bb2d3834344858b1c1f85a' as const;
const PINNED_ENCODED =
  '0x00000000000000000000000000000000000000000000000000000000000000200000000000000000000000000000000000000000000000000000000000007a690000000000000000000000000000000000000000000000000000000000007a6a000000000000000000000000f39fd6e51aad88f6f4ce6ab8827279cfffb9226600000000000000000000000070997970c51812dc3a010c7d01b50e0d17dc79c80000000000000000000000000000000000000000000000000000000000000007000000000000000000000000000000000000000000000000000000000000000200000000000000000000000000000000000000000000000000000000000000e00000000000000000000000000000000000000000000000000000000000000004deadbeef00000000000000000000000000000000000000000000000000000000' as const;

describe('MessageLib mirrors (pinned vector, byte-compatibility guard)', () => {
  it('computeMessageId matches MessageLib.id', () => {
    expect(computeMessageId(message)).toBe(PINNED_ID);
  });

  it('encodeMessage matches MessageLib.encode', () => {
    expect(encodeMessage(message)).toBe(PINNED_ENCODED);
  });

  it('decodeMessage round-trips MessageLib.encode output', () => {
    const decoded = decodeMessage(PINNED_ENCODED);
    expect(decoded).toEqual({ ...message, sender: message.sender, receiver: message.receiver });
    expect(computeMessageId(decoded)).toBe(PINNED_ID);
  });
});

describe('MessageStore', () => {
  it('accepts a dispatch whose encoded bytes hash to the observed id', () => {
    const store = new MessageStore();
    expect(store.recordDispatched(PINNED_ID, PINNED_ENCODED)).toBe(true);

    const record = store.get(PINNED_ID)!;
    expect(record.quorum).toBe(2);
    expect(record.encoded).toBe(PINNED_ENCODED);
    expect(record.deliveredCount).toBe(0);
    expect(record.acked).toBe(false);
  });

  it('rejects a dispatch whose bytes do not hash to the observed id', () => {
    const store = new MessageStore();
    const wrongId = '0x1111111111111111111111111111111111111111111111111111111111111111';
    expect(store.recordDispatched(wrongId, PINNED_ENCODED)).toBe(false);
    expect(store.get(wrongId)).toBeUndefined();
  });

  it('rejects undecodable bytes without throwing', () => {
    const store = new MessageStore();
    expect(store.recordDispatched(PINNED_ID, '0xdeadbeef')).toBe(false);
  });

  it('tracks tried adapters, delivery progress, and acknowledgment', () => {
    const store = new MessageStore();
    store.recordDispatched(PINNED_ID, PINNED_ENCODED);

    store.recordTriedVia(PINNED_ID, '0xAAAA000000000000000000000000000000000001');
    store.recordTriedVia(PINNED_ID, '0xAAAA000000000000000000000000000000000001'); // dedup
    store.recordTriedVia(PINNED_ID, '0xAAAA000000000000000000000000000000000002');
    store.recordDeliveryProgress(PINNED_ID, '0xBBBB000000000000000000000000000000000001', 1);

    const record = store.get(PINNED_ID)!;
    expect([...record.adaptersTried]).toEqual([
      '0xaaaa000000000000000000000000000000000001',
      '0xaaaa000000000000000000000000000000000002',
    ]);
    expect(record.adaptersDelivered.has('0xbbbb000000000000000000000000000000000001')).toBe(true);
    expect(record.deliveredCount).toBe(1);

    // Delivery count never regresses on out-of-order logs.
    store.recordDeliveryProgress(PINNED_ID, '0xBBBB000000000000000000000000000000000002', 2);
    store.recordDeliveryProgress(PINNED_ID, '0xBBBB000000000000000000000000000000000001', 1);
    expect(store.get(PINNED_ID)!.deliveredCount).toBe(2);

    store.recordAcked(PINNED_ID);
    expect(store.get(PINNED_ID)!.acked).toBe(true);
  });

  it('ignores lifecycle events for unknown messages', () => {
    const store = new MessageStore();
    const unknown = '0x2222222222222222222222222222222222222222222222222222222222222222';
    store.recordTriedVia(unknown, '0xAAAA000000000000000000000000000000000001');
    store.recordDeliveryProgress(unknown, '0xBBBB000000000000000000000000000000000001', 1);
    store.recordAcked(unknown);
    expect(store.get(unknown)).toBeUndefined();
  });
});
