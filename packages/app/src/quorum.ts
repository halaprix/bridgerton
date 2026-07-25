/** Pure helpers for quorum send configuration; kept dependency-free for unit testing. */

/**
 * Parses a JSON adapter map (`{"name": "0x..."}`) from an environment variable,
 * dropping entries whose values are not well-formed addresses.
 */
export function parseAdapters(raw: string | undefined): Record<string, `0x${string}`> {
  if (!raw) return {};
  let parsed: unknown;
  try {
    parsed = JSON.parse(raw);
  } catch {
    return {};
  }
  if (typeof parsed !== 'object' || parsed === null || Array.isArray(parsed)) return {};

  const adapters: Record<string, `0x${string}`> = {};
  for (const [name, address] of Object.entries(parsed)) {
    if (typeof address === 'string' && /^0x[0-9a-fA-F]{40}$/.test(address)) {
      adapters[name] = address as `0x${string}`;
    }
  }
  return adapters;
}

/**
 * Clamps a delivery quorum threshold to the valid range for the selected adapter count:
 * at least 1, at most the number of selected adapters (0 when nothing is selected).
 */
export function clampThreshold(threshold: number, selectedCount: number): number {
  if (selectedCount <= 0) return 0;
  if (!Number.isFinite(threshold)) return 1;
  return Math.min(Math.max(Math.trunc(threshold), 1), selectedCount);
}

/** Sums per-adapter fees into the total transaction value. */
export function sumFees(fees: bigint[]): bigint {
  return fees.reduce((total, fee) => total + fee, 0n);
}
