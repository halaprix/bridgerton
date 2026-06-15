import { describe, it, expect } from 'vitest';
import { isFinal } from '../src/finality';
import type { Observation, ChainConfig } from '../src/types';

describe('isFinal', () => {
  const dummyObservation: Observation = {
    srcChainId: 1,
    dstChainId: 2,
    messageId: '0x1111111111111111111111111111111111111111111111111111111111111111',
    success: true,
    returnDataHash: '0x2222222222222222222222222222222222222222222222222222222222222222',
    txHash: '0x3333333333333333333333333333333333333333333333333333333333333333',
    blockNumber: 100n,
    observedAt: 1000,
  };

  describe('blocks policy', () => {
    const policy: ChainConfig['finality'] = { type: 'blocks', depth: 12 };

    it('returns false when latestBlock is less than o.blockNumber + depth (depth - 1)', () => {
      expect(isFinal(dummyObservation, 111n, 0n, policy)).toBe(false);
    });

    it('returns true when latestBlock equals o.blockNumber + depth (exactly depth)', () => {
      expect(isFinal(dummyObservation, 112n, 0n, policy)).toBe(true);
    });

    it('returns true when latestBlock is greater than o.blockNumber + depth', () => {
      expect(isFinal(dummyObservation, 120n, 0n, policy)).toBe(true);
    });
  });

  describe('finalized policy', () => {
    const policy: ChainConfig['finality'] = { type: 'finalized' };

    it('returns false when finalizedBlock is below o.blockNumber', () => {
      expect(isFinal(dummyObservation, 200n, 99n, policy)).toBe(false);
    });

    it('returns true when finalizedBlock equals o.blockNumber', () => {
      expect(isFinal(dummyObservation, 200n, 100n, policy)).toBe(true);
    });

    it('returns true when finalizedBlock is above o.blockNumber', () => {
      expect(isFinal(dummyObservation, 200n, 105n, policy)).toBe(true);
    });
  });
});
