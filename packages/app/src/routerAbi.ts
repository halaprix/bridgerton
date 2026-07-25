import { parseAbi } from 'viem';

export const routerAbi = parseAbi([
  'function sendMessage(uint64 dstChainId, address receiver, bytes payload, address adapter) payable returns (bytes32)',
  'function sendMessage(uint64 dstChainId, address receiver, bytes payload, address[] adapters, uint8 threshold, uint256[] fees) payable returns (bytes32)',
  'function retryMessage((uint64 srcChainId, uint64 dstChainId, address sender, address receiver, uint64 nonce, uint8 quorum, bytes payload) message, address adapter) payable',
  'function acknowledge((bytes32 messageId, uint64 dstChainId, bool success, bytes32 returnDataHash) receipt, bytes[] signatures)',
  'function statusOf(bytes32 messageId) view returns (uint8)',
  'function deliveryCountOf(bytes32 messageId) view returns (uint8)',
  'event MessageSent(bytes32 indexed messageId, uint64 indexed dstChainId, address indexed sender, address receiver, address adapter, uint64 nonce)',
  'event MessageDispatched(bytes32 indexed messageId, uint8 quorum, bytes message)',
  'event MessageDeliveryProgress(bytes32 indexed messageId, address indexed adapter, uint8 count, uint8 threshold)',
  'event MessageRetried(bytes32 indexed messageId, address indexed adapter)',
]);

export const adapterAbi = parseAbi([
  'function estimateFee(uint64 dstChainId, bytes encodedMessage) view returns (uint256)',
]);

export const STATUS_LABELS = ['None', 'Pending', 'Delivered', 'Acknowledged'] as const;
