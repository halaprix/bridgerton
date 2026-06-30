import { parseAbi } from 'viem';

export const routerAbi = parseAbi([
  'function sendMessage(uint64 dstChainId, address receiver, bytes payload, address adapter) payable returns (bytes32)',
  'function statusOf(bytes32 messageId) view returns (uint8)',
  'event MessageSent(bytes32 indexed messageId, uint64 indexed dstChainId, address indexed sender, address receiver, address adapter, uint64 nonce)',
]);

export const adapterAbi = parseAbi([
  'function estimateFee(uint64 dstChainId, bytes encodedMessage) view returns (uint256)',
]);

export const STATUS_LABELS = ['None', 'Pending', 'Delivered', 'Acknowledged'] as const;
