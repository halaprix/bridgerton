/**
 * Record representing a sent cross-chain message tracked for acknowledgment timeout.
 */
export interface SentRecord {
  /** Deterministic 32-byte message identifier. */
  messageId: `0x${string}`;
  /** Source chain ID where message originated. */
  srcChainId: number;
  /** Unix timestamp (ms) when message send was observed. */
  sentAt: number;
  /** Whether the message has been acknowledged by keeper on destination chain. */
  acknowledged: boolean;
}

interface InternalSentEntry {
  record: SentRecord;
  reported: boolean;
}

/**
 * Tracks outbound message sent timestamps and acknowledgments to detect timeout events.
 *
 * Fed from MessageSent and MessageAcknowledged logs on the source chain; expired IDs are logged as retry suggestions.
 */
export class AckTimeoutTracker {
  private records = new Map<`0x${string}`, InternalSentEntry>();

  /**
   * Constructs an AckTimeoutTracker instance.
   * @param timeoutMs Acknowledgment timeout threshold in milliseconds.
   */
  constructor(private timeoutMs: number) {}

  /**
   * Records a sent cross-chain message.
   * Idempotent per `messageId`: subsequent calls with the same `messageId` will keep the original `sentAt` timestamp.
   *
   * @param messageId Unique deterministic message identifier.
   * @param srcChainId Source chain ID where message originated.
   * @param sentAt Unix timestamp (ms) when message was sent.
   */
  recordSent(messageId: `0x${string}`, srcChainId: number, sentAt: number): void {
    if (this.records.has(messageId)) {
      return;
    }
    this.records.set(messageId, {
      record: {
        messageId,
        srcChainId,
        sentAt,
        acknowledged: false,
      },
      reported: false,
    });
  }

  /**
   * Marks a cross-chain message as acknowledged.
   *
   * @param messageId Unique deterministic message identifier.
   */
  recordAcked(messageId: `0x${string}`): void {
    const entry = this.records.get(messageId);
    if (entry) {
      entry.record.acknowledged = true;
    }
  }

  /**
   * Re-arms the timeout clock for a message after a retry has been submitted.
   * Resets `sentAt` and clears the reported flag so the message can expire (and be
   * returned by findExpired) again if it remains unacknowledged.
   *
   * @param messageId Unique deterministic message identifier.
   * @param sentAt Unix timestamp (ms) of the retry submission.
   */
  rearm(messageId: `0x${string}`, sentAt: number): void {
    const entry = this.records.get(messageId);
    if (entry && !entry.record.acknowledged) {
      entry.record.sentAt = sentAt;
      entry.reported = false;
    }
  }

  /**
   * Identifies messages that have exceeded the acknowledgment timeout.
   * Returns records where `acknowledged` is false and `now >= sentAt + timeoutMs`.
   * Each expired record is returned AT MOST ONCE across calls (marked as reported).
   *
   * @param now Current Unix timestamp (ms).
   * @return Array of expired SentRecord items.
   */
  findExpired(now: number): SentRecord[] {
    const expired: SentRecord[] = [];
    for (const entry of this.records.values()) {
      if (!entry.record.acknowledged && !entry.reported && now >= entry.record.sentAt + this.timeoutMs) {
        entry.reported = true;
        expired.push({ ...entry.record });
      }
    }
    return expired;
  }
}
