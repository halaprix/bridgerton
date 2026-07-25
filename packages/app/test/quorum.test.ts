import { describe, it, expect } from 'vitest';
import { parseAdapters, clampThreshold, sumFees } from '../src/quorum';

const A1 = '0x00000000000000000000000000000000000000A1';
const A2 = '0x00000000000000000000000000000000000000A2';

describe('parseAdapters', () => {
  it('parses a valid adapter map', () => {
    expect(parseAdapters(JSON.stringify({ ccip: A1, layerzero: A2 }))).toEqual({ ccip: A1, layerzero: A2 });
  });

  it('returns empty for missing, malformed, or non-object input', () => {
    expect(parseAdapters(undefined)).toEqual({});
    expect(parseAdapters('not-json')).toEqual({});
    expect(parseAdapters('[1,2]')).toEqual({});
    expect(parseAdapters('"str"')).toEqual({});
  });

  it('drops entries with malformed addresses', () => {
    expect(parseAdapters(JSON.stringify({ good: A1, bad: '0x123', worse: 42 }))).toEqual({ good: A1 });
  });
});

describe('clampThreshold', () => {
  it('clamps into [1, selectedCount]', () => {
    expect(clampThreshold(0, 3)).toBe(1);
    expect(clampThreshold(-5, 3)).toBe(1);
    expect(clampThreshold(2, 3)).toBe(2);
    expect(clampThreshold(7, 3)).toBe(3);
    expect(clampThreshold(2.9, 3)).toBe(2);
    expect(clampThreshold(Number.NaN, 3)).toBe(1);
  });

  it('is 0 when nothing is selected', () => {
    expect(clampThreshold(2, 0)).toBe(0);
  });
});

describe('sumFees', () => {
  it('sums bigint fees', () => {
    expect(sumFees([])).toBe(0n);
    expect(sumFees([1n, 2n, 3n])).toBe(6n);
  });
});
