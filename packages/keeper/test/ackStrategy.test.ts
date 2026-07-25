import { describe, it, expect, vi } from 'vitest';
import { privateKeyToAccount } from 'viem/accounts';
import { createAckStrategy, NO_TX, type AckStrategyDeps } from '../src/ackStrategy';
import { signAck } from '../src/signer';
import type { ReceivedSignature } from '../src/aggHttp';
import type { AckReceipt, KeeperIdentityConfig, Observation } from '../src/types';

const keeperAccounts = [
  privateKeyToAccount('0x0000000000000000000000000000000000000000000000000000000000000001'),
  privateKeyToAccount('0x0000000000000000000000000000000000000000000000000000000000000002'),
  privateKeyToAccount('0x0000000000000000000000000000000000000000000000000000000000000003'),
];
const keeperAddresses = keeperAccounts.map((a) => a.address);

const receipt: AckReceipt = {
  messageId: '0x1111111111111111111111111111111111111111111111111111111111111111',
  dstChainId: 84532n,
  success: true,
  returnDataHash: '0x2222222222222222222222222222222222222222222222222222222222222222',
};

const observation: Observation = {
  srcChainId: 31337,
  dstChainId: 84532,
  messageId: receipt.messageId,
  success: true,
  returnDataHash: receipt.returnDataHash,
  txHash: '0x3333333333333333333333333333333333333333333333333333333333333333',
  blockNumber: 100n,
  observedAt: 1000,
};

function keeperConfig(overrides: Partial<KeeperIdentityConfig>): KeeperIdentityConfig {
  return {
    privateKey: '0x0000000000000000000000000000000000000000000000000000000000000001',
    role: 'solo',
    keeperAddresses,
    ackThreshold: 2,
    ...overrides,
  };
}

function makeDeps(overrides: Partial<AckStrategyDeps> = {}): AckStrategyDeps & {
  submitAckMock: ReturnType<typeof vi.fn>;
  readSourceStatusMock: ReturnType<typeof vi.fn>;
} {
  const submitAckMock = vi.fn().mockResolvedValue('0xtxhash');
  const readSourceStatusMock = vi.fn().mockResolvedValue(1);
  return {
    keeper: keeperConfig({}),
    ackTimeoutMs: 1000,
    submitAck: submitAckMock,
    readSourceStatus: readSourceStatusMock,
    submitAckMock,
    readSourceStatusMock,
    ...overrides,
  };
}

describe('ackStrategy solo', () => {
  it('submits a single-signature acknowledgment on the source chain', async () => {
    const deps = makeDeps({ keeper: keeperConfig({ role: 'solo' }) });
    const strategy = createAckStrategy(deps);

    const tx = await strategy.sendAck(observation, receipt, '0xsig');

    expect(tx).toBe('0xtxhash');
    expect(deps.submitAckMock).toHaveBeenCalledWith(31337, receipt, ['0xsig']);
    strategy.stop();
  });
});

describe('ackStrategy follower', () => {
  it('posts the signature to the aggregator and re-posts after timeout while still Sent', async () => {
    const post = vi.fn().mockResolvedValue(undefined);
    let currentTime = 0;
    const deps = makeDeps({
      keeper: keeperConfig({ role: 'follower', aggregatorUrl: 'http://agg:9500' }),
      post,
      now: () => currentTime,
    });
    const strategy = createAckStrategy(deps);

    const tx = await strategy.sendAck(observation, receipt, '0xsig');
    expect(tx).toBe(NO_TX);
    expect(post).toHaveBeenCalledWith('http://agg:9500', receipt, '0xsig', 31337);

    // Before timeout: no re-post.
    currentTime = 500;
    await strategy.tick();
    expect(post).toHaveBeenCalledTimes(1);

    // After timeout with source still Sent: re-post.
    currentTime = 1500;
    await strategy.tick();
    expect(post).toHaveBeenCalledTimes(2);
    expect(deps.readSourceStatusMock).toHaveBeenCalledWith(31337, receipt.messageId);
    strategy.stop();
  });

  it('stops tracking once the source router reports acknowledgment', async () => {
    const post = vi.fn().mockResolvedValue(undefined);
    let currentTime = 0;
    const deps = makeDeps({
      keeper: keeperConfig({ role: 'follower', aggregatorUrl: 'http://agg:9500' }),
      post,
      now: () => currentTime,
    });
    deps.readSourceStatusMock.mockResolvedValue(3); // Acknowledged
    const strategy = createAckStrategy(deps);

    await strategy.sendAck(observation, receipt, '0xsig');
    currentTime = 2000;
    await strategy.tick();
    expect(post).toHaveBeenCalledTimes(1);

    // Entry evicted: a later tick does not even read status again.
    deps.readSourceStatusMock.mockClear();
    currentTime = 4000;
    await strategy.tick();
    expect(deps.readSourceStatusMock).not.toHaveBeenCalled();
    strategy.stop();
  });

  it('propagates post failure so the pipeline requeues the observation', async () => {
    const post = vi.fn().mockRejectedValue(new Error('aggregator down'));
    const deps = makeDeps({
      keeper: keeperConfig({ role: 'follower', aggregatorUrl: 'http://agg:9500' }),
      post,
    });
    const strategy = createAckStrategy(deps);

    await expect(strategy.sendAck(observation, receipt, '0xsig')).rejects.toThrow('aggregator down');
    strategy.stop();
  });
});

describe('ackStrategy aggregator', () => {
  function makeAggregator(deps: ReturnType<typeof makeDeps>) {
    let handler: ((r: ReceivedSignature) => Promise<void>) | undefined;
    const close = vi.fn();
    const startServer = vi.fn((_port: number, onSignature: (r: ReceivedSignature) => Promise<void>) => {
      handler = onSignature;
      return { close } as unknown as ReturnType<NonNullable<AckStrategyDeps['startServer']>>;
    });
    const strategy = createAckStrategy({
      ...deps,
      keeper: keeperConfig({ role: 'aggregator', listenPort: 9500 }),
      startServer,
    });
    return { strategy, post: (r: ReceivedSignature) => handler!(r), close, startServer };
  }

  it('submits once its own plus follower signatures reach the threshold', async () => {
    const deps = makeDeps();
    const { strategy, post } = makeAggregator(deps);

    const ownSig = await signAck(receipt, keeperAccounts[0]);
    const tx1 = await strategy.sendAck(observation, receipt, ownSig);
    expect(tx1).toBe(NO_TX);
    expect(deps.submitAckMock).not.toHaveBeenCalled();

    const followerSig = await signAck(receipt, keeperAccounts[1]);
    await post({ receipt, signature: followerSig, srcChainId: 31337 });

    expect(deps.submitAckMock).toHaveBeenCalledTimes(1);
    const [srcChainId, submittedReceipt, sigs] = deps.submitAckMock.mock.calls[0];
    expect(srcChainId).toBe(31337);
    expect(submittedReceipt).toEqual(receipt);
    expect(sigs).toHaveLength(2);
    strategy.stop();
  });

  it('never double-submits when extra signatures arrive after the quorum', async () => {
    const deps = makeDeps();
    const { strategy, post } = makeAggregator(deps);

    await strategy.sendAck(observation, receipt, await signAck(receipt, keeperAccounts[0]));
    await post({ receipt, signature: await signAck(receipt, keeperAccounts[1]), srcChainId: 31337 });
    await post({ receipt, signature: await signAck(receipt, keeperAccounts[2]), srcChainId: 31337 });

    expect(deps.submitAckMock).toHaveBeenCalledTimes(1);
    strategy.stop();
  });

  it('rolls back the submitted mark when the on-chain submission fails', async () => {
    const deps = makeDeps();
    deps.submitAckMock.mockRejectedValueOnce(new Error('rpc down')).mockResolvedValueOnce('0xtxhash');
    const { strategy, post } = makeAggregator(deps);

    await strategy.sendAck(observation, receipt, await signAck(receipt, keeperAccounts[0]));
    await expect(
      post({ receipt, signature: await signAck(receipt, keeperAccounts[1]), srcChainId: 31337 }),
    ).rejects.toThrow('rpc down');

    // A third signature re-triggers the (rolled-back) quorum.
    await post({ receipt, signature: await signAck(receipt, keeperAccounts[2]), srcChainId: 31337 });
    expect(deps.submitAckMock).toHaveBeenCalledTimes(2);
    strategy.stop();
  });

  it('closes the signature server on stop', async () => {
    const deps = makeDeps();
    const { strategy, close } = makeAggregator(deps);
    strategy.stop();
    expect(close).toHaveBeenCalled();
  });
});
