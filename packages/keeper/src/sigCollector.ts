import { recoverMessageAddress } from 'viem';
import { ackDigest } from './signer.js';
import type { AckReceipt } from './types.js';

/**
 * Collects keeper signatures for acknowledgment receipts until a quorum threshold is reached.
 *
 * Signatures are keyed by the receipt's ack digest — not by messageId — so keepers that
 * disagree about a receipt's `success` or `returnDataHash` accumulate in separate buckets
 * and can never be mixed into one on-chain submission.
 */
export class SigCollector {
  private keepers: Set<string>;
  private byDigest = new Map<`0x${string}`, Map<string, `0x${string}`>>();
  private submitted = new Set<`0x${string}`>();

  /**
   * @param keeperAddresses Addresses of all keepers whose signatures are accepted.
   * @param threshold Number of distinct keeper signatures required for a quorum.
   */
  constructor(
    keeperAddresses: `0x${string}`[],
    private threshold: number,
  ) {
    this.keepers = new Set(keeperAddresses.map((a) => a.toLowerCase()));
  }

  /**
   * Verifies and records a signature for a receipt.
   *
   * The signature must recover (over the EIP-191 wrapped ack digest) to a configured keeper.
   * Duplicate signatures from the same signer are ignored.
   *
   * @param receipt - The acknowledgment receipt the signature covers.
   * @param signature - EIP-191 signature to verify and record.
   * @returns `accepted` whether the signature was recorded, and `ready` whether the
   * digest now has a full quorum (and has not been submitted yet).
   */
  async addSignature(
    receipt: AckReceipt,
    signature: `0x${string}`,
  ): Promise<{ accepted: boolean; ready: boolean }> {
    const digest = ackDigest(receipt);
    if (this.submitted.has(digest)) {
      return { accepted: false, ready: false };
    }

    let signer: string;
    try {
      signer = (await recoverMessageAddress({ message: { raw: digest }, signature })).toLowerCase();
    } catch {
      return { accepted: false, ready: false };
    }
    if (!this.keepers.has(signer)) {
      return { accepted: false, ready: false };
    }

    let bucket = this.byDigest.get(digest);
    if (!bucket) {
      bucket = new Map();
      this.byDigest.set(digest, bucket);
    }
    const isNew = !bucket.has(signer);
    if (isNew) {
      bucket.set(signer, signature);
    }

    return { accepted: isNew, ready: bucket.size >= this.threshold };
  }

  /**
   * Returns the quorum signatures for a receipt, sorted by strictly ascending signer address
   * (the order the Router's acknowledge verification requires), or null if the quorum is not
   * yet reached or the digest was already submitted.
   */
  readySignatures(receipt: AckReceipt): `0x${string}`[] | null {
    const digest = ackDigest(receipt);
    if (this.submitted.has(digest)) return null;
    const bucket = this.byDigest.get(digest);
    if (!bucket || bucket.size < this.threshold) return null;

    return [...bucket.entries()]
      .sort(([a], [b]) => (a < b ? -1 : 1))
      .slice(0, this.threshold)
      .map(([, sig]) => sig);
  }

  /**
   * Marks a receipt's digest as submitted so further signatures are ignored and the
   * acknowledgment is never double-submitted. The signature bucket is kept so a failed
   * submission can be rolled back with unmarkSubmitted.
   */
  markSubmitted(receipt: AckReceipt): void {
    this.submitted.add(ackDigest(receipt));
  }

  /**
   * Reverses markSubmitted after a failed on-chain submission so a later
   * signature can re-trigger the quorum.
   */
  unmarkSubmitted(receipt: AckReceipt): void {
    this.submitted.delete(ackDigest(receipt));
  }
}
