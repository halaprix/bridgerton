import { encodeAbiParameters, keccak256, parseAbiParameters, type LocalAccount } from 'viem';
import type { AckReceipt } from './types.js';

/**
 * Computes the keccak256 digest of an acknowledgment receipt.
 *
 * @remarks
 * ABI encodes `(bytes32 messageId, uint64 dstChainId, bool success, bytes32 returnDataHash)`
 * matching the on-chain Router digest specification.
 *
 * @param r - The acknowledgment receipt to digest.
 * @returns The 32-byte keccak256 hash digest.
 */
export function ackDigest(r: AckReceipt): `0x${string}` {
  return keccak256(
    encodeAbiParameters(parseAbiParameters('bytes32, uint64, bool, bytes32'), [
      r.messageId,
      r.dstChainId,
      r.success,
      r.returnDataHash,
    ]),
  );
}

/**
 * Signs an acknowledgment receipt using an EIP-191 personal message signature.
 *
 * @remarks
 * The signature is generated over the raw `ackDigest(r)` to match the on-chain Router's
 * `ECDSA.toEthSignedMessageHash` signature verification contract.
 *
 * @param r - The acknowledgment receipt to sign.
 * @param account - The local account holding the keeper's private key.
 * @returns The hex-encoded signature.
 */
export async function signAck(r: AckReceipt, account: LocalAccount): Promise<`0x${string}`> {
  return account.signMessage({
    message: { raw: ackDigest(r) },
  });
}
