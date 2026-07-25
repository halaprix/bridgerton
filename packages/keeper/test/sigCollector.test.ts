import { describe, it, expect } from 'vitest';
import { recoverMessageAddress } from 'viem';
import { privateKeyToAccount } from 'viem/accounts';
import { SigCollector } from '../src/sigCollector';
import { ackDigest, signAck } from '../src/signer';
import type { AckReceipt } from '../src/types';

const keeperAccounts = [
  privateKeyToAccount('0x0000000000000000000000000000000000000000000000000000000000000001'),
  privateKeyToAccount('0x0000000000000000000000000000000000000000000000000000000000000002'),
  privateKeyToAccount('0x0000000000000000000000000000000000000000000000000000000000000003'),
];
const outsiderAccount = privateKeyToAccount(
  '0x00000000000000000000000000000000000000000000000000000000000000ff',
);

const keeperAddresses = keeperAccounts.map((a) => a.address);

const receipt: AckReceipt = {
  messageId: '0x1111111111111111111111111111111111111111111111111111111111111111',
  dstChainId: 2n,
  success: true,
  returnDataHash: '0x2222222222222222222222222222222222222222222222222222222222222222',
};

describe('SigCollector', () => {
  it('reports ready only once the threshold of distinct keeper signatures arrives', async () => {
    const collector = new SigCollector(keeperAddresses, 2);

    const first = await collector.addSignature(receipt, await signAck(receipt, keeperAccounts[0]));
    expect(first).toEqual({ accepted: true, ready: false });
    expect(collector.readySignatures(receipt)).toBeNull();

    const second = await collector.addSignature(receipt, await signAck(receipt, keeperAccounts[1]));
    expect(second).toEqual({ accepted: true, ready: true });
    expect(collector.readySignatures(receipt)).toHaveLength(2);
  });

  it('returns signatures sorted by strictly ascending signer address', async () => {
    const collector = new SigCollector(keeperAddresses, 3);
    for (const account of keeperAccounts) {
      await collector.addSignature(receipt, await signAck(receipt, account));
    }

    const sigs = collector.readySignatures(receipt)!;
    const digest = ackDigest(receipt);
    const signers = await Promise.all(
      sigs.map((signature) => recoverMessageAddress({ message: { raw: digest }, signature })),
    );
    const lowered = signers.map((s) => s.toLowerCase());
    expect([...lowered].sort()).toEqual(lowered);
  });

  it('rejects signatures from non-keepers and duplicate signers', async () => {
    const collector = new SigCollector(keeperAddresses, 2);

    const outsider = await collector.addSignature(receipt, await signAck(receipt, outsiderAccount));
    expect(outsider).toEqual({ accepted: false, ready: false });

    const sig = await signAck(receipt, keeperAccounts[0]);
    expect(await collector.addSignature(receipt, sig)).toEqual({ accepted: true, ready: false });
    expect(await collector.addSignature(receipt, sig)).toEqual({ accepted: false, ready: false });
    expect(collector.readySignatures(receipt)).toBeNull();
  });

  it('rejects garbage signatures without throwing', async () => {
    const collector = new SigCollector(keeperAddresses, 1);
    const result = await collector.addSignature(receipt, '0xdeadbeef');
    expect(result).toEqual({ accepted: false, ready: false });
  });

  it('keys buckets by digest so disagreeing receipts never mix', async () => {
    const collector = new SigCollector(keeperAddresses, 2);
    const disagreeing: AckReceipt = { ...receipt, success: false };

    await collector.addSignature(receipt, await signAck(receipt, keeperAccounts[0]));
    const second = await collector.addSignature(disagreeing, await signAck(disagreeing, keeperAccounts[1]));

    // One vote per digest: neither bucket reaches the threshold.
    expect(second.ready).toBe(false);
    expect(collector.readySignatures(receipt)).toBeNull();
    expect(collector.readySignatures(disagreeing)).toBeNull();
  });

  it('markSubmitted blocks re-submission; unmarkSubmitted rolls back after a failed send', async () => {
    const collector = new SigCollector(keeperAddresses, 2);
    await collector.addSignature(receipt, await signAck(receipt, keeperAccounts[0]));
    await collector.addSignature(receipt, await signAck(receipt, keeperAccounts[1]));

    collector.markSubmitted(receipt);
    expect(collector.readySignatures(receipt)).toBeNull();
    expect(await collector.addSignature(receipt, await signAck(receipt, keeperAccounts[2]))).toEqual({
      accepted: false,
      ready: false,
    });

    collector.unmarkSubmitted(receipt);
    expect(collector.readySignatures(receipt)).toHaveLength(2);
  });
});
