/**
 * Configuration for a single blockchain network.
 * Specifies RPC endpoint, router contract address, adapters, and finality criteria.
 */
export interface ChainConfig {
  /** Chain identifier (e.g., 1 for Ethereum mainnet, 11155111 for Sepolia). */
  chainId: number;
  /** Human-readable chain name (e.g., "ethereum", "sepolia"). */
  name: string;
  /** RPC endpoint URL for network access. */
  rpc: string;
  /** Router contract address on this chain. */
  router: `0x${string}`;
  /** Named adapter addresses on this chain, used for automatic retry failover. */
  adapters: Record<string, `0x${string}`>;
  /** Finality criteria: either N block confirmations or "finalized" state. */
  finality: { type: 'blocks'; depth: number } | { type: 'finalized' };
}

/**
 * Role this keeper process plays in the acknowledgment quorum.
 * - `solo`: single keeper, signs and submits 1-of-1 acknowledgments directly.
 * - `aggregator`: signs, collects follower signatures over HTTP, and submits M-of-N acknowledgments.
 * - `follower`: signs and posts signatures to the aggregator; never submits transactions.
 */
export type KeeperRole = 'solo' | 'aggregator' | 'follower';

/**
 * Identity and quorum configuration for this keeper process.
 */
export interface KeeperIdentityConfig {
  /** Private key of this keeper's signer (64 hex digits after 0x prefix). */
  privateKey: `0x${string}`;
  /** Quorum role of this process. */
  role: KeeperRole;
  /** Base URL of the aggregator's signature endpoint (required for followers). */
  aggregatorUrl?: string;
  /** TCP port for the signature collection server (required for aggregators). */
  listenPort?: number;
  /** Addresses of all keepers in the quorum (used to verify incoming signatures). */
  keeperAddresses: `0x${string}`[];
  /** Number of distinct keeper signatures required per acknowledgment. */
  ackThreshold: number;
}

/**
 * Automatic delivery-failover configuration.
 */
export interface RetryConfig {
  /** Whether the keeper retries undelivered messages via alternate adapters. */
  enabled: boolean;
  /** How long (ms) a message may sit without reaching its delivery quorum before a retry fires. */
  timeoutMs: number;
  /** Maximum number of retries the keeper will attempt per message. */
  maxRetriesPerMessage: number;
}

/**
 * Top-level keeper configuration.
 * Defines chains, identity, quorum, retry, and timing parameters for the keeper service.
 */
export interface KeeperConfig {
  /** Array of chain configurations; must contain at least one chain. */
  chains: ChainConfig[];
  /** Identity and acknowledgment-quorum settings for this keeper process. */
  keeper: KeeperIdentityConfig;
  /** Automatic delivery-failover settings. */
  retry: RetryConfig;
  /** Timeout in milliseconds for waiting on message acknowledgments. */
  ackTimeoutMs: number;
  /** Interval in milliseconds between observation polls. */
  pollIntervalMs: number;
}

/**
 * An observed cross-chain message outcome on a destination chain.
 * Records execution result and metadata for later verification and acknowledgment.
 */
export interface Observation {
  /** Source chain ID where the message was sent (read from the MessageExecuted event). */
  srcChainId: number;
  /** Destination chain ID where the message executed. */
  dstChainId: number;
  /** Hash of the message being observed. */
  messageId: `0x${string}`;
  /** Whether execution succeeded on the destination chain. */
  success: boolean;
  /** Keccak256 hash of execution return data. */
  returnDataHash: `0x${string}`;
  /** Transaction hash on the destination chain. */
  txHash: `0x${string}`;
  /** Block number on the destination chain containing the execution. */
  blockNumber: bigint;
  /** Unix timestamp (ms) when observation was recorded. */
  observedAt: number;
}

/**
 * Receipt data for a cross-chain message acknowledgment.
 * Encodes message outcome to be included in a signed acknowledgment transaction.
 */
export type AckReceipt = {
  /** Hash of the message being acknowledged. */
  messageId: `0x${string}`;
  /** Destination chain ID where this message was executed. */
  dstChainId: bigint;
  /** Whether the message execution succeeded. */
  success: boolean;
  /** Keccak256 hash of the execution return data. */
  returnDataHash: `0x${string}`;
};

/**
 * A reconstructed cross-chain message, mirroring the on-chain MessageLib.Message struct.
 * Assembled from MessageDispatched events so the keeper can retry delivery via retryMessage.
 */
export interface CrossChainMessage {
  /** Source chain ID. */
  srcChainId: bigint;
  /** Destination chain ID. */
  dstChainId: bigint;
  /** Original sender address on the source chain. */
  sender: `0x${string}`;
  /** Target receiver address on the destination chain. */
  receiver: `0x${string}`;
  /** Source router sequence nonce. */
  nonce: bigint;
  /** Delivery quorum threshold (M of N). */
  quorum: number;
  /** Opaque message payload bytes. */
  payload: `0x${string}`;
}
