import { describe, it, expect, vi, afterEach } from 'vitest';
import type { Server } from 'node:http';
import { startSignatureServer, postSignature, decodeSignaturePost, type ReceivedSignature } from '../src/aggHttp';
import type { AckReceipt } from '../src/types';

const receipt: AckReceipt = {
  messageId: '0x1111111111111111111111111111111111111111111111111111111111111111',
  dstChainId: 84532n,
  success: true,
  returnDataHash: '0x2222222222222222222222222222222222222222222222222222222222222222',
};

let server: Server | undefined;

function listeningUrl(s: Server): string {
  const address = s.address();
  if (typeof address === 'string' || address === null) throw new Error('unexpected server address');
  return `http://127.0.0.1:${address.port}`;
}

async function startOnEphemeralPort(
  onSignature: (r: ReceivedSignature) => Promise<void>,
): Promise<{ url: string }> {
  server = startSignatureServer(0, onSignature);
  await new Promise<void>((resolve) => server!.once('listening', resolve));
  return { url: listeningUrl(server) };
}

afterEach(async () => {
  if (server) {
    await new Promise((resolve) => server!.close(resolve));
    server = undefined;
  }
});

describe('aggHttp', () => {
  it('round-trips a signature post to the handler with bigint restored', async () => {
    const received: ReceivedSignature[] = [];
    const { url } = await startOnEphemeralPort(async (r) => {
      received.push(r);
    });

    await postSignature(url, receipt, '0xabcd', 31337);

    expect(received).toHaveLength(1);
    expect(received[0].receipt).toEqual(receipt);
    expect(received[0].signature).toBe('0xabcd');
    expect(received[0].srcChainId).toBe(31337);
  });

  it('postSignature retries once and then succeeds', async () => {
    let calls = 0;
    const { url } = await startOnEphemeralPort(async () => {
      calls++;
      if (calls === 1) throw new Error('first attempt fails');
    });

    await expect(postSignature(url, receipt, '0xabcd', 1)).resolves.toBeUndefined();
    expect(calls).toBe(2);
  });

  it('postSignature throws after both attempts fail so the pipeline requeues', async () => {
    const { url } = await startOnEphemeralPort(async () => {
      throw new Error('handler down');
    });

    await expect(postSignature(url, receipt, '0xabcd', 1)).rejects.toThrow();
  });

  it('rejects malformed bodies with 400 without invoking the handler', async () => {
    const handler = vi.fn();
    const { url } = await startOnEphemeralPort(handler);

    const res = await fetch(`${url}/ack-signatures`, {
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify({ receipt: { messageId: 'nope' } }),
    });

    expect(res.status).toBe(400);
    expect(handler).not.toHaveBeenCalled();
  });

  it('returns 404 for unknown paths', async () => {
    const { url } = await startOnEphemeralPort(async () => {});
    const res = await fetch(`${url}/other`, { method: 'POST', body: '{}' });
    expect(res.status).toBe(404);
  });

  it('decodeSignaturePost validates each field', () => {
    const valid = {
      receipt: {
        messageId: receipt.messageId,
        dstChainId: '84532',
        success: true,
        returnDataHash: receipt.returnDataHash,
      },
      signature: '0xabcd',
      srcChainId: 31337,
    };

    expect(decodeSignaturePost(valid).receipt.dstChainId).toBe(84532n);
    expect(() => decodeSignaturePost({ ...valid, signature: 'xyz' })).toThrow(/signature/);
    expect(() => decodeSignaturePost({ ...valid, srcChainId: '31337' })).toThrow(/srcChainId/);
    expect(() =>
      decodeSignaturePost({ ...valid, receipt: { ...valid.receipt, dstChainId: 'abc' } }),
    ).toThrow(/dstChainId/);
  });
});
