import { routerAbi } from './abi.js';
import type { AckReceipt } from './types.js';

/**
 * Interface representing a wallet client capable of submitting `acknowledge` transactions.
 */
export interface AckWallet {
  /**
   * Invokes a contract write method on the blockchain.
   *
   * @param args - Transaction arguments for calling `acknowledge`.
   * @returns Transaction hash of the submitted transaction.
   */
  writeContract(args: {
    address: `0x${string}`;
    abi: typeof routerAbi;
    functionName: 'acknowledge';
    args: [
      {
        messageId: `0x${string}`;
        dstChainId: bigint;
        success: boolean;
        returnDataHash: `0x${string}`;
      },
      `0x${string}`,
    ];
    chain?: unknown;
    account?: unknown;
  }): Promise<`0x${string}`>;
}

/**
 * Transmits a signed acknowledgment receipt to the source chain router contract.
 *
 * @param wallet - Wallet client used to execute contract writes.
 * @param sourceRouter - Address of the router contract on the source chain.
 * @param receipt - Acknowledgment receipt containing message outcome details.
 * @param signature - EIP-191 signature produced by keeper signer.
 * @returns Transaction hash of the submitted acknowledgment transaction.
 */
export async function sendAck(
  wallet: AckWallet,
  sourceRouter: `0x${string}`,
  receipt: AckReceipt,
  signature: `0x${string}`,
): Promise<`0x${string}`> {
  return wallet.writeContract({
    address: sourceRouter,
    abi: routerAbi,
    functionName: 'acknowledge',
    args: [
      {
        messageId: receipt.messageId,
        dstChainId: receipt.dstChainId,
        success: receipt.success,
        returnDataHash: receipt.returnDataHash,
      },
      signature,
    ],
  });
}
