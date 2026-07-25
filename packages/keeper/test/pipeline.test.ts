import { describe, it, expect, vi } from 'vitest';
import { ObservationQueue } from '../src/queue';
import { tick, type PipelineDeps } from '../src/pipeline';
import type { Observation, AckReceipt, ChainConfig } from '../src/types';

describe('pipeline', () => {
  const sampleObservation: Observation = {
    srcChainId: 1,
    dstChainId: 2,
    messageId: '0x1111111111111111111111111111111111111111111111111111111111111111',
    success: true,
    returnDataHash: '0x2222222222222222222222222222222222222222222222222222222222222222',
    txHash: '0x3333333333333333333333333333333333333333333333333333333333333333',
    blockNumber: 100n,
    observedAt: 1000,
  };

  const sampleReceipt: AckReceipt = {
    messageId: sampleObservation.messageId,
    dstChainId: BigInt(sampleObservation.dstChainId),
    success: sampleObservation.success,
    returnDataHash: sampleObservation.returnDataHash,
  };

  function createMockDeps(overrides: Partial<PipelineDeps> = {}): {
    deps: PipelineDeps;
    queue: ObservationQueue;
    verifyMock: ReturnType<typeof vi.fn>;
    signMock: ReturnType<typeof vi.fn>;
    sendAckMock: ReturnType<typeof vi.fn>;
    latestBlockMock: ReturnType<typeof vi.fn>;
    finalizedBlockMock: ReturnType<typeof vi.fn>;
    policyForMock: ReturnType<typeof vi.fn>;
    logMock: ReturnType<typeof vi.fn>;
  } {
    const queue = new ObservationQueue();
    const latestBlockMock = vi.fn().mockResolvedValue(120n);
    const finalizedBlockMock = vi.fn().mockResolvedValue(100n);
    const policyForMock = vi.fn().mockReturnValue({ type: 'blocks', depth: 10 } as ChainConfig['finality']);
    const verifyMock = vi.fn().mockResolvedValue(sampleReceipt);
    const signMock = vi.fn().mockResolvedValue('0xsig');
    const sendAckMock = vi.fn().mockResolvedValue('0xtxhash');
    const logMock = vi.fn();

    const deps: PipelineDeps = {
      queue,
      finality: {
        latestBlock: latestBlockMock,
        finalizedBlock: finalizedBlockMock,
        policyFor: policyForMock,
      },
      verify: verifyMock,
      sign: signMock,
      sendAck: sendAckMock,
      log: logMock,
      ...overrides,
    };

    return {
      deps,
      queue,
      verifyMock,
      signMock,
      sendAckMock,
      latestBlockMock,
      finalizedBlockMock,
      policyForMock,
      logMock,
    };
  }

  it('happy path: processes observation, signs, and sends ack', async () => {
    const { deps, queue, verifyMock, signMock, sendAckMock } = createMockDeps();
    queue.push(sampleObservation);

    const result = await tick(deps);

    expect(result).toEqual({ acked: 1, dropped: 0, deferred: 0 });
    expect(queue.size()).toBe(0);
    expect(verifyMock).toHaveBeenCalledWith(sampleObservation);
    expect(signMock).toHaveBeenCalledWith(sampleReceipt);
    expect(sendAckMock).toHaveBeenCalledWith(sampleObservation, sampleReceipt, '0xsig');
  });

  it('not-final observation: defers and keeps observation in queue', async () => {
    const { deps, queue, latestBlockMock } = createMockDeps();
    latestBlockMock.mockResolvedValue(105n); // block 100 + depth 10 = 110 required, so 105 is not final
    queue.push(sampleObservation);

    const result = await tick(deps);

    expect(result).toEqual({ acked: 0, dropped: 0, deferred: 1 });
    expect(queue.size()).toBe(1);
  });

  it('verify returns null: drops observation without requeuing', async () => {
    const { deps, queue, verifyMock, logMock } = createMockDeps();
    verifyMock.mockResolvedValue(null);
    queue.push(sampleObservation);

    const result = await tick(deps);

    expect(result).toEqual({ acked: 0, dropped: 1, deferred: 0 });
    expect(queue.size()).toBe(0);
    expect(logMock).toHaveBeenCalled();
  });

  it('sendAck throws error: defers observation, requeues, and succeeds on second tick', async () => {
    const { deps, queue, sendAckMock } = createMockDeps();
    sendAckMock.mockRejectedValueOnce(new Error('RPC network error'));
    queue.push(sampleObservation);

    // First tick: sendAck fails
    const result1 = await tick(deps);
    expect(result1).toEqual({ acked: 0, dropped: 0, deferred: 1 });
    expect(queue.size()).toBe(1);

    // Second tick: sendAck succeeds
    sendAckMock.mockResolvedValueOnce('0xtxhash2');
    const result2 = await tick(deps);
    expect(result2).toEqual({ acked: 1, dropped: 0, deferred: 0 });
    expect(queue.size()).toBe(0);
  });

  it('pipeline end-to-end with fake deps: 3 observations — one final+verified (acked), one not final (deferred), one verify-null (dropped)', async () => {
    // Test: single tick processing multiple observations with different outcomes
    const obs1Final: Observation = {
      ...sampleObservation,
      messageId: '0x1111111111111111111111111111111111111111111111111111111111111111',
      blockNumber: 100n,
    };

    const obs2NotFinal: Observation = {
      ...sampleObservation,
      messageId: '0x2222222222222222222222222222222222222222222222222222222222222222',
      blockNumber: 115n, // Recent block, not final yet (needs 10 more blocks)
    };

    const obs3Reorg: Observation = {
      ...sampleObservation,
      messageId: '0x3333333333333333333333333333333333333333333333333333333333333333',
      blockNumber: 105n,
    };

    const { deps, queue, verifyMock } = createMockDeps();

    // obs3 will fail verification (reorg scenario)
    verifyMock.mockImplementation(async (o: Observation) => {
      if (o.messageId === obs3Reorg.messageId) {
        return null;
      }
      return {
        messageId: o.messageId,
        dstChainId: BigInt(o.dstChainId),
        success: o.success,
        returnDataHash: o.returnDataHash,
      };
    });

    queue.push(obs1Final);
    queue.push(obs2NotFinal);
    queue.push(obs3Reorg);

    const result = await tick(deps);

    expect(result).toEqual({ acked: 1, dropped: 1, deferred: 1 });
    expect(queue.size()).toBe(1); // obs2NotFinal stays queued
  });
});
