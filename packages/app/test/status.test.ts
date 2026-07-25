import { describe, it, expect } from 'vitest';
import { deriveDisplayStatus } from '../src/status';

describe('deriveDisplayStatus', () => {
  it('Acknowledged on the source chain wins over everything', () => {
    expect(
      deriveDisplayStatus({ sourceStatus: 3, destStatus: 2, deliveryCount: 2, threshold: 2, loading: false }),
    ).toEqual({ status: 'Acknowledged' });
  });

  it('Delivered when the destination executed', () => {
    expect(
      deriveDisplayStatus({ sourceStatus: 1, destStatus: 2, deliveryCount: 2, threshold: 2, loading: false }),
    ).toEqual({ status: 'Delivered' });
  });

  it('Delivering with progress while votes accumulate below quorum', () => {
    expect(
      deriveDisplayStatus({ sourceStatus: 1, destStatus: 0, deliveryCount: 1, threshold: 2, loading: false }),
    ).toEqual({ status: 'Delivering', progress: { count: 1, threshold: 2 } });
  });

  it('Pending while the source shows Sent and no votes have landed', () => {
    expect(
      deriveDisplayStatus({ sourceStatus: 1, destStatus: 0, deliveryCount: 0, threshold: 2, loading: false }),
    ).toEqual({ status: 'Pending' });
  });

  it('Pending while first reads are in flight', () => {
    expect(deriveDisplayStatus({ threshold: 2, loading: true })).toEqual({ status: 'Pending' });
  });

  it('Unknown when nothing is known and reads settled', () => {
    expect(
      deriveDisplayStatus({ sourceStatus: 0, destStatus: 0, deliveryCount: 0, threshold: 1, loading: false }),
    ).toEqual({ status: 'Unknown' });
  });
});
