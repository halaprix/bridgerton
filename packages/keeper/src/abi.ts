import { parseAbi } from 'viem';

/**
 * Viem ABI for the router contract.
 * Includes events for message lifecycle tracking and functions for acknowledgments and state queries.
 */
export const routerAbi = parseAbi([
  'event MessageSent(bytes32 indexed messageId, uint64 indexed dstChainId, address indexed sender, address receiver, address adapter, uint64 nonce)',
  'event MessageExecuted(bytes32 indexed messageId, bool success, bytes32 returnDataHash)',
  'event MessageAcknowledged(bytes32 indexed messageId, bool success)',
  'function acknowledge((bytes32 messageId, uint64 dstChainId, bool success, bytes32 returnDataHash) receipt, bytes signature)',
  'function statusOf(bytes32 messageId) view returns (uint8)',
  'function receiptOf(bytes32 messageId) view returns ((bytes32 messageId, uint64 dstChainId, bool success, bytes32 returnDataHash))',
]);
