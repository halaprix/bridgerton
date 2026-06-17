import { describe, it, expect } from 'vitest';
import { keccak256, encodeAbiParameters, parseAbiParameters, recoverMessageAddress } from 'viem';
import { privateKeyToAccount } from 'viem/accounts';
import { ackDigest, signAck } from '../src/signer';
import type { AckReceipt } from '../src/types';

describe('signer', () => {
  const dummyReceipt: AckReceipt = {
    messageId: '0x1111111111111111111111111111111111111111111111111111111111111111',
    dstChainId: 11155111n,
    success: true,
    returnDataHash: '0x2222222222222222222222222222222222222222222222222222222222222222',
  };

  const privateKey = '0x0000000000000000000000000000000000000000000000000000000000000001';
  const account = privateKeyToAccount(privateKey);

  describe('ackDigest', () => {
    it('computes keccak256 hash matching independent ABI encoding', () => {
      const expectedDigest = keccak256(
        encodeAbiParameters(parseAbiParameters('bytes32, uint64, bool, bytes32'), [
          dummyReceipt.messageId,
          dummyReceipt.dstChainId,
          dummyReceipt.success,
          dummyReceipt.returnDataHash,
        ]),
      );

      const digest = ackDigest(dummyReceipt);
      expect(digest).toBe(expectedDigest);
    });
  });

  describe('signAck', () => {
    it('produces EIP-191 signature recoverable to account address', async () => {
      const digest = ackDigest(dummyReceipt);
      const signature = await signAck(dummyReceipt, account);

      const recoveredAddress = await recoverMessageAddress({
        message: { raw: digest },
        signature,
      });

      expect(recoveredAddress).toBe(account.address);
    });
  });
});
