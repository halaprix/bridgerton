import { describe, it, expect } from 'vitest';
import { AckTimeoutTracker, SentRecord } from '../src/retry';

describe('AckTimeoutTracker', () => {
  const timeoutMs = 1000;
  const messageId: `0x${string}` = '0x1111111111111111111111111111111111111111111111111111111111111111';
  const srcChainId = 1;

  it('detects expiry exactly at timeout boundary (now == sentAt + timeoutMs)', () => {
    const tracker = new AckTimeoutTracker(timeoutMs);
    const sentAt = 1000;

    tracker.recordSent(messageId, srcChainId, sentAt);

    // One ms before timeout
    expect(tracker.findExpired(sentAt + timeoutMs - 1)).toEqual([]);

    // Exactly at timeout boundary
    const expired = tracker.findExpired(sentAt + timeoutMs);
    expect(expired).toHaveLength(1);
    expect(expired[0]).toEqual<SentRecord>({
      messageId,
      srcChainId,
      sentAt,
      acknowledged: false,
    });
  });

  it('does not return records that were acknowledged before expiry', () => {
    const tracker = new AckTimeoutTracker(timeoutMs);
    const sentAt = 1000;

    tracker.recordSent(messageId, srcChainId, sentAt);
    tracker.recordAcked(messageId);

    // Even past timeout
    expect(tracker.findExpired(sentAt + timeoutMs + 500)).toEqual([]);
  });

  it('returns expired record once only', () => {
    const tracker = new AckTimeoutTracker(timeoutMs);
    const sentAt = 1000;

    tracker.recordSent(messageId, srcChainId, sentAt);

    const expiredFirstCall = tracker.findExpired(sentAt + timeoutMs);
    expect(expiredFirstCall).toHaveLength(1);

    // Subsequent calls should return empty list
    const expiredSecondCall = tracker.findExpired(sentAt + timeoutMs + 100);
    expect(expiredSecondCall).toEqual([]);
  });

  it('ensures recordSent is idempotent (second call does not reset sentAt)', () => {
    const tracker = new AckTimeoutTracker(timeoutMs);
    const initialSentAt = 1000;
    const secondSentAt = 2000;

    tracker.recordSent(messageId, srcChainId, initialSentAt);
    // Duplicate call with later timestamp
    tracker.recordSent(messageId, srcChainId, secondSentAt);

    // Should expire based on initialSentAt (1000 + 1000 = 2000), not secondSentAt (2000 + 1000 = 3000)
    const expiredAt2000 = tracker.findExpired(initialSentAt + timeoutMs);
    expect(expiredAt2000).toHaveLength(1);
    expect(expiredAt2000[0].sentAt).toBe(initialSentAt);
  });

  it('retry tracker: ack arriving BEFORE findExpired at expiry boundary suppresses it', () => {
    // Test: interleaved recordSent/recordAcked ordering
    // Ack arriving before findExpired should prevent expiry from being reported
    const tracker = new AckTimeoutTracker(timeoutMs);
    const sentAt = 1000;

    tracker.recordSent(messageId, srcChainId, sentAt);

    // Ack arrives before expiry check
    tracker.recordAcked(messageId);

    // At exact expiry boundary, findExpired should not return it
    const expired = tracker.findExpired(sentAt + timeoutMs);
    expect(expired).toEqual([]);
  });

  it('retry tracker: ack for unknown id is a no-op', () => {
    // Test: recordAcked on a messageId that was never sent should be safe
    const tracker = new AckTimeoutTracker(timeoutMs);
    const unknownMessageId: `0x${string}` = '0x9999999999999999999999999999999999999999999999999999999999999999';

    // Should not throw
    tracker.recordAcked(unknownMessageId);

    // Should not affect findExpired results
    const expired = tracker.findExpired(2000);
    expect(expired).toEqual([]);
  });

  it('rearm resets the clock and clears the reported flag', () => {
    const tracker = new AckTimeoutTracker(timeoutMs);
    tracker.recordSent(messageId, srcChainId, 0);

    expect(tracker.findExpired(timeoutMs)).toHaveLength(1);
    // Reported: not returned again.
    expect(tracker.findExpired(timeoutMs * 5)).toEqual([]);

    tracker.rearm(messageId, 2000);
    expect(tracker.findExpired(2000 + timeoutMs - 1)).toEqual([]);
    const expired = tracker.findExpired(2000 + timeoutMs);
    expect(expired).toHaveLength(1);
    expect(expired[0].sentAt).toBe(2000);
  });

  it('rearm is a no-op for acknowledged or unknown messages', () => {
    const tracker = new AckTimeoutTracker(timeoutMs);
    tracker.recordSent(messageId, srcChainId, 0);
    tracker.recordAcked(messageId);

    tracker.rearm(messageId, 2000);
    expect(tracker.findExpired(2000 + timeoutMs)).toEqual([]);

    tracker.rearm('0x9999999999999999999999999999999999999999999999999999999999999999', 0);
  });

});
