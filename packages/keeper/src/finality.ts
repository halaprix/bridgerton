import type { ChainConfig, Observation } from './types.js';

/**
 * Evaluates whether an observation on a chain has reached finality based on policy.
 *
 * - For a `blocks` policy, the observation is final when `latestBlock >= o.blockNumber + BigInt(depth)`.
 * - For a `finalized` policy, the observation is final when `finalizedBlock >= o.blockNumber`.
 *
 * @param o - The observation to check.
 * @param latestBlock - The latest block number recorded for the chain.
 * @param finalizedBlock - The latest finalized block number recorded for the chain.
 * @param policy - The finality policy configured for the chain (`blocks` or `finalized`).
 * @returns `true` if the observation is considered final, `false` otherwise.
 */
export function isFinal(
  o: Observation,
  latestBlock: bigint,
  finalizedBlock: bigint,
  policy: ChainConfig['finality'],
): boolean {
  if (policy.type === 'blocks') {
    return latestBlock >= o.blockNumber + BigInt(policy.depth);
  }
  if (policy.type === 'finalized') {
    return finalizedBlock >= o.blockNumber;
  }
  return false;
}
