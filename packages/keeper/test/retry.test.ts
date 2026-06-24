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
});
