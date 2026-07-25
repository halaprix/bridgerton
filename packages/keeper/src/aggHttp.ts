import { createServer, type Server } from 'node:http';
import type { AckReceipt } from './types.js';

/**
 * Wire format for a follower-to-aggregator signature post.
 * `dstChainId` travels as a decimal string because JSON has no bigint.
 */
export interface SignaturePost {
  /** The acknowledgment receipt the signature covers. */
  receipt: {
    messageId: `0x${string}`;
    dstChainId: string;
    success: boolean;
    returnDataHash: `0x${string}`;
  };
  /** EIP-191 keeper signature over the receipt's ack digest. */
  signature: `0x${string}`;
  /** Source chain the acknowledgment must be submitted on. */
  srcChainId: number;
}

/** Decoded form of a signature post with the receipt's bigint restored. */
export interface ReceivedSignature {
  receipt: AckReceipt;
  signature: `0x${string}`;
  srcChainId: number;
}

const SIGNATURE_PATH = '/ack-signatures';
const MAX_BODY_BYTES = 64 * 1024;

/**
 * Starts the aggregator's HTTP endpoint for collecting follower signatures.
 *
 * Exposes POST /ack-signatures. Malformed requests get a 400; handler errors get a 500;
 * accepted signatures get a 200. The handler is awaited so followers see submission errors.
 *
 * @param port - TCP port to listen on.
 * @param onSignature - Callback invoked with each decoded signature post.
 * @returns The listening server (call `close()` to shut down).
 */
export function startSignatureServer(
  port: number,
  onSignature: (received: ReceivedSignature) => Promise<void>,
): Server {
  const server = createServer((req, res) => {
    if (req.method !== 'POST' || req.url !== SIGNATURE_PATH) {
      res.writeHead(404, { 'content-type': 'application/json' });
      res.end(JSON.stringify({ error: 'not found' }));
      return;
    }

    let body = '';
    let dropped = false;
    req.on('data', (chunk) => {
      body += chunk;
      if (body.length > MAX_BODY_BYTES) {
        dropped = true;
        res.writeHead(413, { 'content-type': 'application/json' });
        res.end(JSON.stringify({ error: 'body too large' }));
        req.destroy();
      }
    });
    req.on('end', () => {
      if (dropped) return;
      void (async () => {
        let decoded: ReceivedSignature;
        try {
          decoded = decodeSignaturePost(JSON.parse(body));
        } catch (err) {
          res.writeHead(400, { 'content-type': 'application/json' });
          res.end(JSON.stringify({ error: err instanceof Error ? err.message : 'invalid body' }));
          return;
        }
        try {
          await onSignature(decoded);
          res.writeHead(200, { 'content-type': 'application/json' });
          res.end(JSON.stringify({ ok: true }));
        } catch (err) {
          res.writeHead(500, { 'content-type': 'application/json' });
          res.end(JSON.stringify({ error: err instanceof Error ? err.message : 'handler failed' }));
        }
      })();
    });
  });

  server.listen(port);
  return server;
}

/**
 * Posts a keeper signature to the aggregator, retrying once on failure.
 *
 * @param aggregatorUrl - Base URL of the aggregator (e.g. http://127.0.0.1:9500).
 * @param receipt - The acknowledgment receipt the signature covers.
 * @param signature - EIP-191 keeper signature over the receipt's ack digest.
 * @param srcChainId - Source chain the acknowledgment must be submitted on.
 * @throws When both the initial attempt and the retry fail, so the caller's pipeline
 * requeues the observation and posts again on a later tick.
 */
export async function postSignature(
  aggregatorUrl: string,
  receipt: AckReceipt,
  signature: `0x${string}`,
  srcChainId: number,
): Promise<void> {
  const payload: SignaturePost = {
    receipt: {
      messageId: receipt.messageId,
      dstChainId: receipt.dstChainId.toString(),
      success: receipt.success,
      returnDataHash: receipt.returnDataHash,
    },
    signature,
    srcChainId,
  };
  const url = new URL(SIGNATURE_PATH, aggregatorUrl).toString();

  let lastError: unknown;
  for (let attempt = 0; attempt < 2; attempt++) {
    try {
      const res = await fetch(url, {
        method: 'POST',
        headers: { 'content-type': 'application/json' },
        body: JSON.stringify(payload),
      });
      if (!res.ok) {
        throw new Error(`aggregator responded ${res.status}`);
      }
      return;
    } catch (err) {
      lastError = err;
    }
  }
  throw lastError instanceof Error ? lastError : new Error(String(lastError));
}

/** Validates and decodes a signature post body, restoring the receipt's bigint field. */
export function decodeSignaturePost(raw: unknown): ReceivedSignature {
  if (typeof raw !== 'object' || raw === null) throw new Error('body must be an object');
  const post = raw as Record<string, unknown>;
  const receipt = post.receipt as Record<string, unknown> | undefined;

  if (typeof receipt !== 'object' || receipt === null) throw new Error('receipt must be an object');
  if (typeof receipt.messageId !== 'string' || !/^0x[0-9a-fA-F]{64}$/.test(receipt.messageId)) {
    throw new Error('receipt.messageId must be a 32-byte hex string');
  }
  if (typeof receipt.dstChainId !== 'string' || !/^\d+$/.test(receipt.dstChainId)) {
    throw new Error('receipt.dstChainId must be a decimal string');
  }
  if (typeof receipt.success !== 'boolean') throw new Error('receipt.success must be a boolean');
  if (typeof receipt.returnDataHash !== 'string' || !/^0x[0-9a-fA-F]{64}$/.test(receipt.returnDataHash)) {
    throw new Error('receipt.returnDataHash must be a 32-byte hex string');
  }
  if (typeof post.signature !== 'string' || !/^0x[0-9a-fA-F]+$/.test(post.signature)) {
    throw new Error('signature must be a hex string');
  }
  if (typeof post.srcChainId !== 'number' || !Number.isInteger(post.srcChainId)) {
    throw new Error('srcChainId must be an integer');
  }

  return {
    receipt: {
      messageId: receipt.messageId as `0x${string}`,
      dstChainId: BigInt(receipt.dstChainId),
      success: receipt.success,
      returnDataHash: receipt.returnDataHash as `0x${string}`,
    },
    signature: post.signature as `0x${string}`,
    srcChainId: post.srcChainId,
  };
}
