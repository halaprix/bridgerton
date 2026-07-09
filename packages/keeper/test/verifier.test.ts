import { describe, it, expect, vi } from 'vitest';
import { verify, VerifierClient } from '../src/verifier';
import type { Observation } from '../src/types';
import { routerAbi } from '../src/abi';

describe('verify', () => {
  const routerAddress = '0x1111111111111111111111111111111111111111' as const;
  const mockMessageId = '0xabc1230000000000000000000000000000000000000000000000000000000000' as const;
  const mockReturnDataHash = '0xdef4560000000000000000000000000000000000000000000000000000000000' as const;

  const cannedObservation: Observation = {
    srcChainId: 11155111,
    dstChainId: 84532,
    messageId: mockMessageId,
    success: true,
    returnDataHash: mockReturnDataHash,
    txHash: '0x789eee0000000000000000000000000000000000000000000000000000000000',
    blockNumber: 105n,
    observedAt: 1700000000000,
  };

  function createMockClient(status: number, receipt: unknown): VerifierClient {
    return {
      readContract: vi.fn().mockImplementation(async ({ functionName, address, abi, args }) => {
        expect(address).toBe(routerAddress);
        expect(abi).toBe(routerAbi);
        expect(args).toEqual([mockMessageId]);

        if (functionName === 'statusOf') {
          return status;
        }
        if (functionName === 'receiptOf') {
          return receipt;
        }
        throw new Error(`Unexpected function call: ${functionName}`);
      }),
    };
  }

  it('happy path: returns AckReceipt with fields built from state read (object shape)', async () => {
    const stateReceipt = {
      messageId: mockMessageId,
      dstChainId: 84532n,
      success: true,
      returnDataHash: mockReturnDataHash,
    };
    const client = createMockClient(2, stateReceipt);

    const result = await verify(client, cannedObservation, routerAddress);

    expect(result).toEqual({
      messageId: mockMessageId,
      dstChainId: 84532n,
      success: true,
      returnDataHash: mockReturnDataHash,
    });
  });

  it('happy path: returns AckReceipt when receipt is returned as a positional array', async () => {
    const stateReceipt = [mockMessageId, 84532n, true, mockReturnDataHash];
    const client = createMockClient(2, stateReceipt);

    const result = await verify(client, cannedObservation, routerAddress);

    expect(result).toEqual({
      messageId: mockMessageId,
      dstChainId: 84532n,
      success: true,
      returnDataHash: mockReturnDataHash,
    });
  });

  it('returns null when status is 0 (None)', async () => {
    const stateReceipt = {
      messageId: mockMessageId,
      dstChainId: 84532n,
      success: true,
      returnDataHash: mockReturnDataHash,
    };
    const client = createMockClient(0, stateReceipt);

    const result = await verify(client, cannedObservation, routerAddress);

    expect(result).toBeNull();
  });

  it('returns null when status is 1 (Sent)', async () => {
    const stateReceipt = {
      messageId: mockMessageId,
      dstChainId: 84532n,
      success: true,
      returnDataHash: mockReturnDataHash,
    };
    const client = createMockClient(1, stateReceipt);

    const result = await verify(client, cannedObservation, routerAddress);

    expect(result).toBeNull();
  });

  it('returns null when returnDataHash mismatches', async () => {
    const stateReceipt = {
      messageId: mockMessageId,
      dstChainId: 84532n,
      success: true,
      returnDataHash: '0x9999990000000000000000000000000000000000000000000000000000000000' as const,
    };
    const client = createMockClient(2, stateReceipt);

    const result = await verify(client, cannedObservation, routerAddress);

    expect(result).toBeNull();
  });

  it('returns null when success state mismatches', async () => {
    const stateReceipt = {
      messageId: mockMessageId,
      dstChainId: 84532n,
      success: false,
      returnDataHash: mockReturnDataHash,
    };
    const client = createMockClient(2, stateReceipt);

    const result = await verify(client, cannedObservation, routerAddress);

    expect(result).toBeNull();
  });

  it('returns null when messageId mismatches', async () => {
    const stateReceipt = {
      messageId: '0x9999990000000000000000000000000000000000000000000000000000000000' as const,
      dstChainId: 84532n,
      success: true,
      returnDataHash: mockReturnDataHash,
    };
    const client = createMockClient(2, stateReceipt);

    const result = await verify(client, cannedObservation, routerAddress);

    expect(result).toBeNull();
  });

  it('returns null if client readContract throws an error', async () => {
    const client: VerifierClient = {
      readContract: vi.fn().mockRejectedValue(new Error('RPC error')),
    };

    const result = await verify(client, cannedObservation, routerAddress);

    expect(result).toBeNull();
  });

  it('verifier reorg simulation: statusOf resolves 2 (Delivered) but receiptOf returnDataHash differs => null', async () => {
    // Test: reorg scenario where status claims delivered but receipt data contradicts observation
    const stateReceipt = {
      messageId: mockMessageId,
      dstChainId: 84532n,
      success: true,
      returnDataHash: '0x9999990000000000000000000000000000000000000000000000000000000000' as const, // Different
    };
    const client = createMockClient(2, stateReceipt);

    const result = await verify(client, cannedObservation, routerAddress);

    expect(result).toBeNull();
  });

  it('verifier reorg simulation: statusOf throws RPC error => verify returns null cleanly', async () => {
    // Test: verify() catches errors from readContract and returns null instead of rejecting
    const client: VerifierClient = {
      readContract: vi.fn().mockRejectedValue(new Error('RPC node timeout')),
    };

    // This should NOT reject; it should return null
    const result = await verify(client, cannedObservation, routerAddress);

    expect(result).toBeNull();
  });
});
