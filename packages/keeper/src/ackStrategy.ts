import { postSignature, startSignatureServer, type ReceivedSignature } from './aggHttp.js';
import { SigCollector } from './sigCollector.js';
import type { AckReceipt, KeeperIdentityConfig, Observation } from './types.js';

/** Placeholder transaction hash returned by paths that do not submit on-chain themselves. */
export const NO_TX = `0x${'0'.repeat(64)}` as const;

/** MessageStatus.Sent as returned by Router.statusOf. */
const STATUS_SENT = 1;

/**
 * Dependencies injected into an acknowledgment strategy.
 */
export interface AckStrategyDeps {
  /** Keeper identity, role, and quorum settings. */
  keeper: KeeperIdentityConfig;
  /** How long a follower waits before re-posting a signature for a still-Sent message. */
  ackTimeoutMs: number;
  /** Submits acknowledge(receipt, signatures) on the given source chain's router. */
  submitAck(srcChainId: number, r: AckReceipt, sigs: `0x${string}`[]): Promise<`0x${string}`>;
  /** Reads Router.statusOf(messageId) on the given source chain. */
  readSourceStatus(srcChainId: number, messageId: `0x${string}`): Promise<number>;
  /** Injectable signature poster (defaults to HTTP postSignature). */
  post?: typeof postSignature;
  /** Injectable signature server factory (defaults to HTTP startSignatureServer). */
  startServer?: typeof startSignatureServer;
  /** Injectable clock, defaulting to Date.now. */
  now?: () => number;
  /** Optional logger for operational diagnostics. */
  log?: (msg: string) => void;
}

/**
 * Role-specific acknowledgment behavior plugged into the pipeline's sendAck dependency.
 */
export interface AckStrategy {
  /** Handles a verified, signed receipt according to the keeper's role. */
  sendAck(o: Observation, r: AckReceipt, sig: `0x${string}`): Promise<`0x${string}`>;
  /** Periodic maintenance; followers re-post signatures for messages still unacknowledged. */
  tick(): Promise<void>;
  /** Releases held resources (the aggregator's HTTP server). */
  stop(): void;
}

/**
 * Builds the acknowledgment strategy for this keeper's role.
 *
 * - solo: signs and submits a 1-of-1 acknowledgment directly.
 * - follower: posts its signature to the aggregator and re-posts on timeout while the
 *   source router still reports Sent (covers aggregator restarts, which lose collected
 *   signatures).
 * - aggregator: feeds its own and followers' signatures into a SigCollector and submits
 *   acknowledge(receipt, signatures) once the quorum threshold is reached.
 */
export function createAckStrategy(deps: AckStrategyDeps): AckStrategy {
  switch (deps.keeper.role) {
    case 'solo':
      return createSoloStrategy(deps);
    case 'follower':
      return createFollowerStrategy(deps);
    case 'aggregator':
      return createAggregatorStrategy(deps);
  }
}

function createSoloStrategy(deps: AckStrategyDeps): AckStrategy {
  return {
    sendAck: (o, r, sig) => deps.submitAck(o.srcChainId, r, [sig]),
    tick: async () => {},
    stop: () => {},
  };
}

interface PendingPost {
  receipt: AckReceipt;
  signature: `0x${string}`;
  srcChainId: number;
  postedAt: number;
}

function createFollowerStrategy(deps: AckStrategyDeps): AckStrategy {
  const post = deps.post ?? postSignature;
  const now = deps.now ?? Date.now;
  const aggregatorUrl = deps.keeper.aggregatorUrl!;
  const pending = new Map<`0x${string}`, PendingPost>();
  let ticking = false;

  return {
    async sendAck(o, r, sig) {
      await post(aggregatorUrl, r, sig, o.srcChainId);
      pending.set(r.messageId, { receipt: r, signature: sig, srcChainId: o.srcChainId, postedAt: now() });
      return NO_TX;
    },

    async tick() {
      if (ticking) return;
      ticking = true;
      try {
        for (const [messageId, entry] of pending) {
          if (now() - entry.postedAt < deps.ackTimeoutMs) continue;

          let status: number;
          try {
            status = await deps.readSourceStatus(entry.srcChainId, messageId);
          } catch {
            continue; // transient RPC failure; retry next tick
          }
          if (status !== STATUS_SENT) {
            pending.delete(messageId); // acknowledged (or unknown): nothing left to do
            continue;
          }

          try {
            await post(aggregatorUrl, entry.receipt, entry.signature, entry.srcChainId);
            entry.postedAt = now();
            deps.log?.(`Re-posted signature for still-unacknowledged message ${messageId}`);
          } catch (err) {
            deps.log?.(
              `Failed to re-post signature for ${messageId}: ${err instanceof Error ? err.message : String(err)}`,
            );
          }
        }
      } finally {
        ticking = false;
      }
    },

    stop: () => {},
  };
}

function createAggregatorStrategy(deps: AckStrategyDeps): AckStrategy {
  const startServer = deps.startServer ?? startSignatureServer;
  const collector = new SigCollector(deps.keeper.keeperAddresses, deps.keeper.ackThreshold);

  /**
   * Adds one signature and submits the acknowledgment if it completes the quorum.
   * Returns the transaction hash when this signature triggered submission, null otherwise.
   */
  async function collect(receipt: AckReceipt, sig: `0x${string}`, srcChainId: number): Promise<`0x${string}` | null> {
    const { ready } = await collector.addSignature(receipt, sig);
    if (!ready) return null;
    const sigs = collector.readySignatures(receipt);
    if (!sigs) return null;

    collector.markSubmitted(receipt);
    try {
      const tx = await deps.submitAck(srcChainId, receipt, sigs);
      deps.log?.(`Submitted ${sigs.length}-sig acknowledgment for ${receipt.messageId}: ${tx}`);
      return tx;
    } catch (err) {
      collector.unmarkSubmitted(receipt);
      throw err;
    }
  }

  const server = startServer(deps.keeper.listenPort!, async (received: ReceivedSignature) => {
    await collect(received.receipt, received.signature, received.srcChainId);
  });

  return {
    async sendAck(o, r, sig) {
      const tx = await collect(r, sig, o.srcChainId);
      return tx ?? NO_TX;
    },
    tick: async () => {},
    stop: () => {
      server.close();
    },
  };
}
