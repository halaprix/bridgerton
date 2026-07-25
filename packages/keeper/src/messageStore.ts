import { decodeAbiParameters, encodeAbiParameters, keccak256, parseAbiParameters } from 'viem';
import type { CrossChainMessage } from './types.js';

/** ABI components of the on-chain MessageLib.Message struct, in field order. */
const MESSAGE_TUPLE = [
  {
    type: 'tuple',
    components: [
      { name: 'srcChainId', type: 'uint64' },
      { name: 'dstChainId', type: 'uint64' },
      { name: 'sender', type: 'address' },
      { name: 'receiver', type: 'address' },
      { name: 'nonce', type: 'uint64' },
      { name: 'quorum', type: 'uint8' },
      { name: 'payload', type: 'bytes' },
    ],
  },
] as const;

/**
 * Mirror of the on-chain `MessageLib.encode`: `abi.encode(Message)`.
 */
export function encodeMessage(m: CrossChainMessage): `0x${string}` {
  return encodeAbiParameters(MESSAGE_TUPLE, [
    {
      srcChainId: m.srcChainId,
      dstChainId: m.dstChainId,
      sender: m.sender,
      receiver: m.receiver,
      nonce: m.nonce,
      quorum: m.quorum,
      payload: m.payload,
    },
  ]);
}

/**
 * Mirror of the on-chain `MessageLib.decode`: `abi.decode(data, (Message))`.
 */
export function decodeMessage(encoded: `0x${string}`): CrossChainMessage {
  const [decoded] = decodeAbiParameters(MESSAGE_TUPLE, encoded);
  return {
    srcChainId: decoded.srcChainId,
    dstChainId: decoded.dstChainId,
    sender: decoded.sender,
    receiver: decoded.receiver,
    nonce: decoded.nonce,
    quorum: decoded.quorum,
    payload: decoded.payload,
  };
}

/**
 * Mirror of the on-chain `MessageLib.id`:
 * keccak256(abi.encode(srcChainId, dstChainId, sender, receiver, nonce, quorum, keccak256(payload))).
 */
export function computeMessageId(m: CrossChainMessage): `0x${string}` {
  return keccak256(
    encodeAbiParameters(parseAbiParameters('uint64, uint64, address, address, uint64, uint8, bytes32'), [
      m.srcChainId,
      m.dstChainId,
      m.sender,
      m.receiver,
      m.nonce,
      m.quorum,
      keccak256(m.payload),
    ]),
  );
}

/**
 * Everything the keeper knows about one outbound message, assembled from source and
 * destination chain events for automatic delivery failover.
 */
export interface MessageRecord {
  /** The reconstructed message, id-verified against the observed messageId. */
  message: CrossChainMessage;
  /** The exact encoded bytes for re-transmission. */
  encoded: `0x${string}`;
  /** Delivery quorum threshold. */
  quorum: number;
  /** Source-side adapters the message has been sent or retried through (lowercase, insertion-ordered). */
  adaptersTried: Set<string>;
  /** Destination-side adapters that have delivered (lowercase). */
  adaptersDelivered: Set<string>;
  /** Highest delivery vote count observed on the destination chain. */
  deliveredCount: number;
  /** Whether the source router has emitted MessageAcknowledged. */
  acked: boolean;
  /** Number of keeper-driven retries attempted so far. */
  retriesAttempted: number;
}

/**
 * In-memory index of outbound messages keyed by messageId.
 *
 * Fed by the sent-watchers: MessageDispatched provides the payload, MessageSent /
 * MessageRetried record the adapters tried, MessageDeliveryProgress tracks destination
 * votes, and MessageAcknowledged closes the record.
 */
export class MessageStore {
  private records = new Map<`0x${string}`, MessageRecord>();

  /**
   * Decodes and stores a dispatched message after verifying that the reconstructed
   * message hashes to the observed messageId. A message that fails the invariant is
   * discarded — the keeper never spends gas retrying guessed bytes.
   *
   * @returns Whether the message was accepted into the store.
   */
  recordDispatched(messageId: `0x${string}`, encodedMessage: `0x${string}`): boolean {
    if (this.records.has(messageId)) {
      return true;
    }

    let message: CrossChainMessage;
    try {
      message = decodeMessage(encodedMessage);
    } catch {
      return false;
    }
    if (computeMessageId(message) !== messageId) {
      return false;
    }

    this.records.set(messageId, {
      message,
      encoded: encodedMessage,
      quorum: message.quorum,
      adaptersTried: new Set(),
      adaptersDelivered: new Set(),
      deliveredCount: 0,
      acked: false,
      retriesAttempted: 0,
    });
    return true;
  }

  /** Records that the message went out through a source-side adapter (send or retry). */
  recordTriedVia(messageId: `0x${string}`, adapter: `0x${string}`): void {
    this.records.get(messageId)?.adaptersTried.add(adapter.toLowerCase());
  }

  /** Records destination-side delivery progress for the message. */
  recordDeliveryProgress(messageId: `0x${string}`, adapter: `0x${string}`, count: number): void {
    const record = this.records.get(messageId);
    if (!record) return;
    record.adaptersDelivered.add(adapter.toLowerCase());
    record.deliveredCount = Math.max(record.deliveredCount, count);
  }

  /** Marks the message acknowledged on its source chain. */
  recordAcked(messageId: `0x${string}`): void {
    const record = this.records.get(messageId);
    if (record) {
      record.acked = true;
    }
  }

  /** Increments the keeper-driven retry counter for the message. */
  incrementRetries(messageId: `0x${string}`): void {
    const record = this.records.get(messageId);
    if (record) {
      record.retriesAttempted++;
    }
  }

  /** Returns the record for a message, if the dispatch has been observed. */
  get(messageId: `0x${string}`): MessageRecord | undefined {
    return this.records.get(messageId);
  }
}
