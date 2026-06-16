import { routerAbi } from './abi.js';
import type { AckReceipt, Observation } from './types.js';

/**
 * Minimal structural client interface for querying contract state for message verification.
 */
export interface VerifierClient {
  /**
   * Reads state from a contract function.
   *
   * @param args - Arguments specifying contract address, ABI, function name, and function arguments.
   * @returns Raw state read result from contract.
   */
  readContract(args: {
    address: `0x${string}`;
    abi: typeof routerAbi;
    functionName: 'statusOf' | 'receiptOf';
    args: [`0x${string}`];
  }): Promise<unknown>;
}

/**
 * Re-verifies an observation against current on-chain contract state on the router.
 *
 * Design principle: "an event is never trusted immediately".
 *
 * Performs state queries:
 * 1. `statusOf(o.messageId)` must be 2 (Delivered).
 * 2. `receiptOf(o.messageId)` must match the observation (`messageId`, `success`, `returnDataHash`).
 *
 * @param client - The contract state reader client.
 * @param o - The observation to verify.
 * @param router - The router contract address.
 * @returns Verified `AckReceipt` constructed directly from on-chain state, or `null` if verification fails.
 */
export async function verify(
  client: VerifierClient,
  o: Observation,
  router: `0x${string}`,
): Promise<AckReceipt | null> {
  try {
    const statusRaw = await client.readContract({
      address: router,
      abi: routerAbi,
      functionName: 'statusOf',
      args: [o.messageId],
    });

    if (Number(statusRaw) !== 2) {
      return null;
    }

    const receiptRaw = await client.readContract({
      address: router,
      abi: routerAbi,
      functionName: 'receiptOf',
      args: [o.messageId],
    });

    if (!receiptRaw || (typeof receiptRaw !== 'object' && !Array.isArray(receiptRaw))) {
      return null;
    }

    let receiptMessageId: `0x${string}`;
    let receiptDstChainId: bigint | number | string;
    let receiptSuccess: boolean;
    let receiptReturnDataHash: `0x${string}`;

    if (Array.isArray(receiptRaw)) {
      receiptMessageId = receiptRaw[0];
      receiptDstChainId = receiptRaw[1];
      receiptSuccess = receiptRaw[2];
      receiptReturnDataHash = receiptRaw[3];
    } else {
      const r = receiptRaw as {
        messageId: `0x${string}`;
        dstChainId: bigint | number | string;
        success: boolean;
        returnDataHash: `0x${string}`;
      };
      receiptMessageId = r.messageId;
      receiptDstChainId = r.dstChainId;
      receiptSuccess = r.success;
      receiptReturnDataHash = r.returnDataHash;
    }

    if (
      receiptMessageId !== o.messageId ||
      receiptSuccess !== o.success ||
      receiptReturnDataHash !== o.returnDataHash
    ) {
      return null;
    }

    return {
      messageId: receiptMessageId,
      dstChainId: BigInt(receiptDstChainId),
      success: receiptSuccess,
      returnDataHash: receiptReturnDataHash,
    };
  } catch {
    return null;
  }
}
