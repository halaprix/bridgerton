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

  describe('signer pinned vector (byte-compatibility guard)', () => {
    it('ABI encoding matches pinned values for Router.sol compatibility', async () => {
      // This test freezes the ABI encoding forever.
      // If this test breaks, the on-chain ACK scheme compatibility broke;
      // do not update the constants without changing Router.sol accordingly.

      const receipt: AckReceipt = {
        messageId: '0x1111111111111111111111111111111111111111111111111111111111111111',
        dstChainId: 2n,
        success: true,
        returnDataHash: '0x2222222222222222222222222222222222222222222222222222222222222222',
      };

      // Computed via: ackDigest(receipt) and signAck(receipt, account)
      // with privateKey 0x0000000000000000000000000000000000000000000000000000000000000001
      // If this test breaks, the on-chain ACK scheme compatibility broke;
      // do not update the constants without changing Router.sol accordingly.
      const PINNED_DIGEST = '0x7e3a8775113dfb479de55adad0ecf8576f0334f6a07d3d9f43b361b1c7873bcb' as const;
      const PINNED_SIGNATURE = '0xbb0f2d2187bcbf1b61d21992be63827e8df178313ea28cb97877984eeb81787a7ce926f3010e3514ee2a236c743d58f76e1fef4ef6cecf78f70ba223df7d53241b' as const;

      const testAccount = privateKeyToAccount('0x0000000000000000000000000000000000000000000000000000000000000001');
      const digest = ackDigest(receipt);
      const signature = await signAck(receipt, testAccount);

      expect(digest).toBe(PINNED_DIGEST);
      expect(signature).toBe(PINNED_SIGNATURE);
    });
  });
});
