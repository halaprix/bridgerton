import { readFileSync } from 'node:fs';
import type { KeeperConfig, ChainConfig, KeeperIdentityConfig, KeeperRole, RetryConfig } from './types.js';

const ADDRESS_RE = /^0x[0-9a-fA-F]{40}$/;
const PRIVATE_KEY_RE = /^0x[0-9a-fA-F]{64}$/;
const ROLES: KeeperRole[] = ['solo', 'aggregator', 'follower'];

/**
 * Load and validate keeper configuration from a JSON file.
 *
 * Accepts the v2 schema (nested `keeper` and `retry` blocks, per-chain `adapters`) and,
 * for backwards compatibility, the legacy v1 shape with a top-level `keeperPrivateKey`,
 * which is normalized to a solo-role keeper with retry disabled.
 *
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

    if (typeof chain.router !== 'string' || !ADDRESS_RE.test(chain.router)) {
      throw new Error(`chains[${i}].router must match /^0x[0-9a-fA-F]{40}$/`);
    }

    const adapters: Record<string, `0x${string}`> = {};
    if (chain.adapters !== undefined) {
      if (typeof chain.adapters !== 'object' || chain.adapters === null || Array.isArray(chain.adapters)) {
        throw new Error(`chains[${i}].adapters must be an object mapping names to addresses`);
      }
      for (const [name, address] of Object.entries(chain.adapters)) {
        if (typeof address !== 'string' || !ADDRESS_RE.test(address)) {
          throw new Error(`chains[${i}].adapters.${name} must match /^0x[0-9a-fA-F]{40}$/`);
        }
        adapters[name] = address as `0x${string}`;
      }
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

    chains.push({ ...chain, adapters } as ChainConfig);
  }

  const keeper = validateKeeperBlock(raw);
  const retry = validateRetryBlock(raw);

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
    keeper,
    retry,
    ackTimeoutMs: raw.ackTimeoutMs,
    pollIntervalMs: raw.pollIntervalMs,
  };
}

/** Validates the `keeper` block, synthesizing a solo-role block from a legacy `keeperPrivateKey`. */
function validateKeeperBlock(raw: Record<string, unknown>): KeeperIdentityConfig {
  if (raw.keeper === undefined) {
    // Legacy v1 shape: top-level keeperPrivateKey means a single solo keeper.
    if (typeof raw.keeperPrivateKey !== 'string' || !PRIVATE_KEY_RE.test(raw.keeperPrivateKey)) {
      throw new Error('keeperPrivateKey must match /^0x[0-9a-fA-F]{64}$/');
    }
    return {
      privateKey: raw.keeperPrivateKey as `0x${string}`,
      role: 'solo',
      keeperAddresses: [],
      ackThreshold: 1,
    };
  }

  const keeper = raw.keeper as Record<string, unknown>;

  if (typeof keeper.privateKey !== 'string' || !PRIVATE_KEY_RE.test(keeper.privateKey)) {
    throw new Error('keeper.privateKey must match /^0x[0-9a-fA-F]{64}$/');
  }

  const role = keeper.role ?? 'solo';
  if (typeof role !== 'string' || !ROLES.includes(role as KeeperRole)) {
    throw new Error("keeper.role must be 'solo', 'aggregator', or 'follower'");
  }

  if (role === 'follower' && (typeof keeper.aggregatorUrl !== 'string' || keeper.aggregatorUrl.length === 0)) {
    throw new Error('keeper.aggregatorUrl is required for follower role');
  }
  if (
    role === 'aggregator' &&
    (typeof keeper.listenPort !== 'number' || !Number.isInteger(keeper.listenPort) || keeper.listenPort <= 0)
  ) {
    throw new Error('keeper.listenPort must be a positive integer for aggregator role');
  }

  const keeperAddresses: `0x${string}`[] = [];
  if (keeper.keeperAddresses !== undefined) {
    if (!Array.isArray(keeper.keeperAddresses)) {
      throw new Error('keeper.keeperAddresses must be an array');
    }
    for (let i = 0; i < keeper.keeperAddresses.length; i++) {
      const address = keeper.keeperAddresses[i];
      if (typeof address !== 'string' || !ADDRESS_RE.test(address)) {
        throw new Error(`keeper.keeperAddresses[${i}] must match /^0x[0-9a-fA-F]{40}$/`);
      }
      keeperAddresses.push(address as `0x${string}`);
    }
  }

  const ackThreshold = keeper.ackThreshold ?? 1;
  if (typeof ackThreshold !== 'number' || !Number.isInteger(ackThreshold) || ackThreshold <= 0) {
    throw new Error('keeper.ackThreshold must be a positive integer');
  }
  if (role !== 'solo' && ackThreshold > keeperAddresses.length) {
    throw new Error('keeper.ackThreshold must not exceed keeper.keeperAddresses length');
  }

  return {
    privateKey: keeper.privateKey as `0x${string}`,
    role: role as KeeperRole,
    aggregatorUrl: keeper.aggregatorUrl as string | undefined,
    listenPort: keeper.listenPort as number | undefined,
    keeperAddresses,
    ackThreshold,
  };
}

/** Validates the optional `retry` block, defaulting to disabled. */
function validateRetryBlock(raw: Record<string, unknown>): RetryConfig {
  if (raw.retry === undefined) {
    return { enabled: false, timeoutMs: 60000, maxRetriesPerMessage: 3 };
  }
  const retry = raw.retry as Record<string, unknown>;

  if (typeof retry.enabled !== 'boolean') {
    throw new Error('retry.enabled must be a boolean');
  }
  const timeoutMs = retry.timeoutMs ?? 60000;
  if (typeof timeoutMs !== 'number' || !Number.isInteger(timeoutMs) || timeoutMs <= 0) {
    throw new Error('retry.timeoutMs must be a positive integer');
  }
  const maxRetriesPerMessage = retry.maxRetriesPerMessage ?? 3;
  if (typeof maxRetriesPerMessage !== 'number' || !Number.isInteger(maxRetriesPerMessage) || maxRetriesPerMessage <= 0) {
    throw new Error('retry.maxRetriesPerMessage must be a positive integer');
  }

  return { enabled: retry.enabled, timeoutMs, maxRetriesPerMessage };
}
