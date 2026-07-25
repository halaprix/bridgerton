import { parseAbi } from 'viem';

/**
 * Viem ABI for the router contract.
 * Includes events for message lifecycle tracking and functions for acknowledgments,
 * delivery retries, and state queries.
 */
export const routerAbi = parseAbi([
  'event MessageSent(bytes32 indexed messageId, uint64 indexed dstChainId, address indexed sender, address receiver, address adapter, uint64 nonce)',
  'event MessageDispatched(bytes32 indexed messageId, uint8 quorum, bytes message)',
  'event MessageDeliveryProgress(bytes32 indexed messageId, address indexed adapter, uint8 count, uint8 threshold)',
  'event MessageExecuted(bytes32 indexed messageId, uint64 indexed srcChainId, bool success, bytes32 returnDataHash)',
  'event MessageAcknowledged(bytes32 indexed messageId, bool success)',
  'event MessageRetried(bytes32 indexed messageId, address indexed adapter)',
  'function acknowledge((bytes32 messageId, uint64 dstChainId, bool success, bytes32 returnDataHash) receipt, bytes[] signatures)',
  'function retryMessage((uint64 srcChainId, uint64 dstChainId, address sender, address receiver, uint64 nonce, uint8 quorum, bytes payload) message, address adapter) payable',
  'function statusOf(bytes32 messageId) view returns (uint8)',
  'function deliveryCountOf(bytes32 messageId) view returns (uint8)',
  'function receiptOf(bytes32 messageId) view returns ((bytes32 messageId, uint64 dstChainId, bool success, bytes32 returnDataHash))',
]);

/**
 * Viem ABI for message adapters, used for fee quoting before retries.
 */
export const adapterAbi = parseAbi([
  'function estimateFee(uint64 dstChainId, bytes encodedMessage) view returns (uint256)',
]);
