import { describe, it, expect } from 'vitest';
import { writeFileSync, mkdtempSync, rmSync } from 'fs';
import { join } from 'path';
import { tmpdir } from 'os';
import { loadConfig } from '../src/config';

describe('loadConfig', () => {
  it('loads config.example.json successfully', () => {
    const config = loadConfig(join(process.cwd(), 'config.example.json'));

    expect(config.chains).toHaveLength(2);
    expect(config.chains[0].chainId).toBe(11155111);
    expect(config.chains[0].name).toBe('sepolia');
    expect(config.chains[0].rpc).toBe('https://rpc.sepolia.org');
    expect(config.chains[0].router).toBe('0x0000000000000000000000000000000000000001');
    expect(config.chains[0].finality).toEqual({ type: 'blocks', depth: 5 });

    expect(config.chains[1].chainId).toBe(84532);
    expect(config.chains[1].name).toBe('base-sepolia');
    expect(config.chains[1].finality).toEqual({ type: 'finalized' });

    expect(config.keeperPrivateKey).toBe('0x0000000000000000000000000000000000000000000000000000000000000001');
    expect(config.ackTimeoutMs).toBe(600000);
    expect(config.pollIntervalMs).toBe(5000);
  });

  it('rejects config missing router', () => {
    const tmpDir = mkdtempSync(join(tmpdir(), 'keeper-'));
    try {
      const configPath = join(tmpDir, 'bad-config.json');
      writeFileSync(
        configPath,
        JSON.stringify({
          chains: [
            {
              chainId: 11155111,
              name: 'sepolia',
              rpc: 'https://rpc.sepolia.org',
              finality: { type: 'blocks', depth: 5 },
            },
          ],
          keeperPrivateKey: '0x0000000000000000000000000000000000000000000000000000000000000001',
          ackTimeoutMs: 600000,
          pollIntervalMs: 5000,
        })
      );

      expect(() => loadConfig(configPath)).toThrow(/router/);
    } finally {
      rmSync(tmpDir, { recursive: true });
    }
  });

  it('rejects unknown finality type', () => {
    const tmpDir = mkdtempSync(join(tmpdir(), 'keeper-'));
    try {
      const configPath = join(tmpDir, 'bad-finality.json');
      writeFileSync(
        configPath,
        JSON.stringify({
          chains: [
            {
              chainId: 11155111,
              name: 'sepolia',
              rpc: 'https://rpc.sepolia.org',
              router: '0x0000000000000000000000000000000000000001',
              finality: { type: 'unknown' },
            },
          ],
          keeperPrivateKey: '0x0000000000000000000000000000000000000000000000000000000000000001',
          ackTimeoutMs: 600000,
          pollIntervalMs: 5000,
        })
      );

      expect(() => loadConfig(configPath)).toThrow(/finality.type/);
    } finally {
      rmSync(tmpDir, { recursive: true });
    }
  });

  it('rejects bad private key', () => {
    const tmpDir = mkdtempSync(join(tmpdir(), 'keeper-'));
    try {
      const configPath = join(tmpDir, 'bad-key.json');
      writeFileSync(
        configPath,
        JSON.stringify({
          chains: [
            {
              chainId: 11155111,
              name: 'sepolia',
              rpc: 'https://rpc.sepolia.org',
              router: '0x0000000000000000000000000000000000000001',
              finality: { type: 'blocks', depth: 5 },
            },
          ],
          keeperPrivateKey: '0xinvalidkey',
          ackTimeoutMs: 600000,
          pollIntervalMs: 5000,
        })
      );

      expect(() => loadConfig(configPath)).toThrow(/keeperPrivateKey/);
    } finally {
      rmSync(tmpDir, { recursive: true });
    }
  });
});
