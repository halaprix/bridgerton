import { describe, it, expect } from 'vitest';
import { writeFileSync, mkdtempSync, rmSync } from 'fs';
import { join } from 'path';
import { tmpdir } from 'os';
import { loadConfig } from '../src/config';

function withTempConfig(config: unknown, fn: (path: string) => void): void {
  const tmpDir = mkdtempSync(join(tmpdir(), 'keeper-'));
  try {
    const configPath = join(tmpDir, 'config.json');
    writeFileSync(configPath, JSON.stringify(config));
    fn(configPath);
  } finally {
    rmSync(tmpDir, { recursive: true });
  }
}

const validChain = {
  chainId: 11155111,
  name: 'sepolia',
  rpc: 'https://rpc.sepolia.org',
  router: '0x0000000000000000000000000000000000000001',
  finality: { type: 'blocks', depth: 5 },
};

const PK = '0x0000000000000000000000000000000000000000000000000000000000000001';

describe('loadConfig', () => {
  it('loads config.example.json successfully', () => {
    const config = loadConfig(join(process.cwd(), 'config.example.json'));

    expect(config.chains).toHaveLength(2);
    expect(config.chains[0].chainId).toBe(11155111);
    expect(config.chains[0].name).toBe('sepolia');
    expect(config.chains[0].rpc).toBe('https://rpc.sepolia.org');
    expect(config.chains[0].router).toBe('0x0000000000000000000000000000000000000001');
    expect(config.chains[0].finality).toEqual({ type: 'blocks', depth: 5 });
    expect(Object.keys(config.chains[0].adapters)).toEqual(['ccip', 'layerzero', 'wormhole']);

    expect(config.chains[1].chainId).toBe(84532);
    expect(config.chains[1].name).toBe('base-sepolia');
    expect(config.chains[1].finality).toEqual({ type: 'finalized' });

    expect(config.keeper.privateKey).toBe(PK);
    expect(config.keeper.role).toBe('solo');
    expect(config.retry.enabled).toBe(false);
    expect(config.ackTimeoutMs).toBe(600000);
    expect(config.pollIntervalMs).toBe(5000);
  });

  it('normalizes legacy top-level keeperPrivateKey into a solo keeper with retry disabled', () => {
    withTempConfig(
      {
        chains: [validChain],
        keeperPrivateKey: PK,
        ackTimeoutMs: 600000,
        pollIntervalMs: 5000,
      },
      (path) => {
        const config = loadConfig(path);
        expect(config.keeper).toEqual({
          privateKey: PK,
          role: 'solo',
          keeperAddresses: [],
          ackThreshold: 1,
        });
        expect(config.retry.enabled).toBe(false);
        expect(config.chains[0].adapters).toEqual({});
      },
    );
  });

  it('loads a full v2 keeper block with retry settings', () => {
    withTempConfig(
      {
        chains: [{ ...validChain, adapters: { local1: '0x0000000000000000000000000000000000000011' } }],
        keeper: {
          privateKey: PK,
          role: 'aggregator',
          listenPort: 9500,
          keeperAddresses: [
            '0x00000000000000000000000000000000000000A1',
            '0x00000000000000000000000000000000000000A2',
            '0x00000000000000000000000000000000000000A3',
          ],
          ackThreshold: 2,
        },
        retry: { enabled: true, timeoutMs: 15000, maxRetriesPerMessage: 5 },
        ackTimeoutMs: 600000,
        pollIntervalMs: 5000,
      },
      (path) => {
        const config = loadConfig(path);
        expect(config.keeper.role).toBe('aggregator');
        expect(config.keeper.listenPort).toBe(9500);
        expect(config.keeper.keeperAddresses).toHaveLength(3);
        expect(config.keeper.ackThreshold).toBe(2);
        expect(config.retry).toEqual({ enabled: true, timeoutMs: 15000, maxRetriesPerMessage: 5 });
        expect(config.chains[0].adapters.local1).toBe('0x0000000000000000000000000000000000000011');
      },
    );
  });

  it('rejects follower without aggregatorUrl', () => {
    withTempConfig(
      {
        chains: [validChain],
        keeper: { privateKey: PK, role: 'follower', keeperAddresses: [], ackThreshold: 1 },
        ackTimeoutMs: 600000,
        pollIntervalMs: 5000,
      },
      (path) => {
        expect(() => loadConfig(path)).toThrow(/aggregatorUrl/);
      },
    );
  });

  it('rejects aggregator without listenPort', () => {
    withTempConfig(
      {
        chains: [validChain],
        keeper: {
          privateKey: PK,
          role: 'aggregator',
          keeperAddresses: ['0x00000000000000000000000000000000000000A1'],
          ackThreshold: 1,
        },
        ackTimeoutMs: 600000,
        pollIntervalMs: 5000,
      },
      (path) => {
        expect(() => loadConfig(path)).toThrow(/listenPort/);
      },
    );
  });

  it('rejects ackThreshold above keeperAddresses length for non-solo roles', () => {
    withTempConfig(
      {
        chains: [validChain],
        keeper: {
          privateKey: PK,
          role: 'aggregator',
          listenPort: 9500,
          keeperAddresses: ['0x00000000000000000000000000000000000000A1'],
          ackThreshold: 2,
        },
        ackTimeoutMs: 600000,
        pollIntervalMs: 5000,
      },
      (path) => {
        expect(() => loadConfig(path)).toThrow(/ackThreshold/);
      },
    );
  });

  it('rejects malformed adapter addresses', () => {
    withTempConfig(
      {
        chains: [{ ...validChain, adapters: { bad: '0x123' } }],
        keeperPrivateKey: PK,
        ackTimeoutMs: 600000,
        pollIntervalMs: 5000,
      },
      (path) => {
        expect(() => loadConfig(path)).toThrow(/adapters.bad/);
      },
    );
  });

  it('rejects config missing router', () => {
    withTempConfig(
      {
        chains: [
          {
            chainId: 11155111,
            name: 'sepolia',
            rpc: 'https://rpc.sepolia.org',
            finality: { type: 'blocks', depth: 5 },
          },
        ],
        keeperPrivateKey: PK,
        ackTimeoutMs: 600000,
        pollIntervalMs: 5000,
      },
      (path) => {
        expect(() => loadConfig(path)).toThrow(/router/);
      },
    );
  });

  it('rejects unknown finality type', () => {
    withTempConfig(
      {
        chains: [{ ...validChain, finality: { type: 'unknown' } }],
        keeperPrivateKey: PK,
        ackTimeoutMs: 600000,
        pollIntervalMs: 5000,
      },
      (path) => {
        expect(() => loadConfig(path)).toThrow(/finality.type/);
      },
    );
  });

  it('rejects bad private key', () => {
    withTempConfig(
      {
        chains: [validChain],
        keeperPrivateKey: '0xinvalidkey',
        ackTimeoutMs: 600000,
        pollIntervalMs: 5000,
      },
      (path) => {
        expect(() => loadConfig(path)).toThrow(/keeperPrivateKey/);
      },
    );
  });
});
