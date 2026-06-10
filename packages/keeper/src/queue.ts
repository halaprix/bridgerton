import type { Observation } from './types.js';

/**
 * In-memory queue for managing cross-chain message observations.
 * Maintains a set of seen message IDs for deduplication across the instance lifetime.
 *
 * @remarks
 * This in-memory implementation is deliberately swappable for a persistent store
 * (e.g., Redis or PostgreSQL) in a multi-keeper future.
 */
export class ObservationQueue {
  private queue: Observation[] = [];
  private seenMessageIds: Set<string> = new Set();

  /**
   * Pushes a new observation onto the queue if its messageId has not been seen before.
   *
   * @param o - The observation to add.
   * @returns `false` if messageId already seen (dedup across full lifetime), `true` otherwise.
   */
  push(o: Observation): boolean {
    if (this.seenMessageIds.has(o.messageId)) {
      return false;
    }
    this.seenMessageIds.add(o.messageId);
    this.queue.push(o);
    return true;
  }

  /**
   * Removes and returns queued observations in FIFO order for which `isReady(o)` returns true.
   *
   * @param isReady - Predicate function returning true if an observation is ready to process.
   * @returns Array of ready observations removed from the queue in FIFO order.
   */
  pull(isReady: (o: Observation) => boolean): Observation[] {
    const pulled: Observation[] = [];
    const remaining: Observation[] = [];

    for (const item of this.queue) {
      if (isReady(item)) {
        pulled.push(item);
      } else {
        remaining.push(item);
      }
    }

    this.queue = remaining;
    return pulled;
  }

  /**
   * Puts an observation back at the END of the queue without tripping deduplication.
   *
   * @param o - The observation to requeue.
   */
  requeue(o: Observation): void {
    this.seenMessageIds.add(o.messageId);
    this.queue.push(o);
  }

  /**
   * Returns the current number of pending items in the queue.
   *
   * @returns Current queue size.
   */
  size(): number {
    return this.queue.length;
  }
}
