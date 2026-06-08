import { readFileSync } from 'node:fs';
import type { KeeperConfig, ChainConfig } from './types.js';

/**
 * Load and validate keeper configuration from a JSON file.
 * @param path - Absolute or relative path to the configuration file.
 * @returns Parsed and validated KeeperConfig object.
 * @throws Error if validation fails, naming the offending field.
 */
export function loadConfig(path: string): KeeperConfig {
  const content = readFileSync(path, 'utf-8');
  const raw = JSON.parse(content);

  // Validate chains
  if (!Array.isArray(raw.chains)) {
    throw new Error('chains must be an array');
  }
  if (raw.chains.length === 0) {
    throw new Error('chains array must not be empty');
  }

  const chains: ChainConfig[] = [];
  for (let i = 0; i < raw.chains.length; i++) {
    const chain = raw.chains[i];

    if (typeof chain.chainId !== 'number' || !Number.isInteger(chain.chainId)) {
      throw new Error(`chains[${i}].chainId must be an integer`);
    }

    if (typeof chain.name !== 'string' || chain.name.length === 0) {
      throw new Error(`chains[${i}].name must be a non-empty string`);
    }

    if (typeof chain.rpc !== 'string' || chain.rpc.length === 0) {
      throw new Error(`chains[${i}].rpc must be a non-empty string`);
    }

    if (typeof chain.router !== 'string' || !/^0x[0-9a-fA-F]{40}$/.test(chain.router)) {
      throw new Error(`chains[${i}].router must match /^0x[0-9a-fA-F]{40}$/`);
    }

    if (!chain.finality || typeof chain.finality !== 'object') {
      throw new Error(`chains[${i}].finality must be an object`);
    }

    if (chain.finality.type === 'blocks') {
      if (typeof chain.finality.depth !== 'number' || !Number.isInteger(chain.finality.depth) || chain.finality.depth <= 0) {
        throw new Error(`chains[${i}].finality.depth must be a positive integer`);
      }
    } else if (chain.finality.type === 'finalized') {
      // finalized type is valid as-is
    } else {
      throw new Error(`chains[${i}].finality.type must be 'blocks' or 'finalized'`);
    }

    chains.push(chain as ChainConfig);
  }

  // Validate keeperPrivateKey
  if (typeof raw.keeperPrivateKey !== 'string' || !/^0x[0-9a-fA-F]{64}$/.test(raw.keeperPrivateKey)) {
    throw new Error('keeperPrivateKey must match /^0x[0-9a-fA-F]{64}$/');
  }

  // Validate ackTimeoutMs
  if (typeof raw.ackTimeoutMs !== 'number' || !Number.isInteger(raw.ackTimeoutMs) || raw.ackTimeoutMs <= 0) {
    throw new Error('ackTimeoutMs must be a positive integer');
  }

  // Validate pollIntervalMs
  if (typeof raw.pollIntervalMs !== 'number' || !Number.isInteger(raw.pollIntervalMs) || raw.pollIntervalMs <= 0) {
    throw new Error('pollIntervalMs must be a positive integer');
  }

  return {
    chains,
    keeperPrivateKey: raw.keeperPrivateKey,
    ackTimeoutMs: raw.ackTimeoutMs,
    pollIntervalMs: raw.pollIntervalMs,
  };
}
