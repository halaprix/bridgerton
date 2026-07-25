/** Pure display-status derivation for a cross-chain message; kept dependency-free for unit testing. */

export type DisplayStatus = 'Pending' | 'Delivering' | 'Delivered' | 'Acknowledged' | 'Unknown';

export interface StatusInputs {
  /** Router.statusOf on the source chain (undefined while loading or on error). */
  sourceStatus?: number;
  /** Router.statusOf on the destination chain. */
  destStatus?: number;
  /** Router.deliveryCountOf on the destination chain. */
  deliveryCount?: number;
  /** The message's delivery quorum threshold. */
  threshold: number;
  /** Whether any of the reads is still in flight. */
  loading: boolean;
}

export interface DerivedStatus {
  status: DisplayStatus;
  /** Set for the Delivering state: quorum votes so far out of the required threshold. */
  progress?: { count: number; threshold: number };
}

/**
 * Derives the badge state from source/destination reads, in precedence order:
 * Acknowledged (source terminal) > Delivered (destination executed) >
 * Delivering x/n (votes accumulating below quorum) > Pending (source Sent) > Unknown.
 */
export function deriveDisplayStatus(inputs: StatusInputs): DerivedStatus {
  const { sourceStatus, destStatus, deliveryCount, threshold, loading } = inputs;

  if (sourceStatus === 3) {
    return { status: 'Acknowledged' };
  }
  if (destStatus === 2) {
    return { status: 'Delivered' };
  }
  if (deliveryCount !== undefined && deliveryCount > 0 && deliveryCount < threshold) {
    return { status: 'Delivering', progress: { count: deliveryCount, threshold } };
  }
  if (sourceStatus === 1) {
    return { status: 'Pending' };
  }
  if (loading) {
    return { status: 'Pending' };
  }
  return { status: 'Unknown' };
}
