/**
 * Configuration for a single blockchain network.
 * Specifies RPC endpoint, router contract address, and finality criteria.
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
  /** Finality criteria: either N block confirmations or "finalized" state. */
  finality: { type: 'blocks'; depth: number } | { type: 'finalized' };
}

/**
 * Top-level keeper configuration.
 * Defines chains, credentials, and timing parameters for the keeper service.
 */
export interface KeeperConfig {
  /** Array of chain configurations; must contain at least one chain. */
  chains: ChainConfig[];
  /** Private key of the keeper signer (64 hex digits after 0x prefix). */
  keeperPrivateKey: `0x${string}`;
  /** Timeout in milliseconds for waiting on message acknowledgments. */
  ackTimeoutMs: number;
  /** Interval in milliseconds between observation polls. */
  pollIntervalMs: number;
}

/**
 * An observed cross-chain message outcome on a source chain.
 * Records execution result and metadata for later verification and acknowledgment.
 */
export interface Observation {
  /** Source chain ID where the message was sent. */
  srcChainId: number;
  /** Destination chain ID where the message is intended to execute. */
  dstChainId: number;
  /** Hash of the message being observed. */
  messageId: `0x${string}`;
  /** Whether execution succeeded on the source chain. */
  success: boolean;
  /** Keccak256 hash of execution return data. */
  returnDataHash: `0x${string}`;
  /** Transaction hash on the source chain. */
  txHash: `0x${string}`;
  /** Block number on the source chain containing the message. */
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
