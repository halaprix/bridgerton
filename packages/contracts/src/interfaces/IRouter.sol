// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {MessageLib, MessageStatus} from "../libraries/MessageLib.sol";

/// @title IRouter
/// @notice Interface for the Bridgerton cross-chain message router.
/// @dev Defines canonical entry points for sending, delivering, acknowledging, and retrying cross-chain messages.
interface IRouter {
    /// @notice Emitted when a cross-chain message is successfully sent.
    /// @dev For quorum sends the event is emitted once per adapter, all sharing the same messageId.
    /// @param messageId Unique identifier of the sent message.
    /// @param dstChainId Destination blockchain domain identifier.
    /// @param sender Original sender address on the source chain.
    /// @param receiver Target recipient address on the destination chain.
    /// @param adapter Address of the adapter used to relay this message.
    /// @param nonce Monotonically incrementing sequence number for this sender.
    event MessageSent(
        bytes32 indexed messageId,
        uint64 indexed dstChainId,
        address indexed sender,
        address receiver,
        address adapter,
        uint64 nonce
    );

    /// @notice Emitted exactly once per logical message send, carrying the full encoded message.
    /// @dev Consumers (e.g., the keeper) use this to reconstruct and retry the message without scraping calldata.
    /// @param messageId Unique identifier of the dispatched message.
    /// @param quorum Number of distinct adapter deliveries required before destination execution.
    /// @param message ABI-encoded MessageLib.Message payload.
    event MessageDispatched(bytes32 indexed messageId, uint8 quorum, bytes message);

    /// @notice Emitted when a cross-chain message is successfully delivered on the destination chain.
    /// @dev Emitted when the delivery quorum is reached, immediately before receiver execution.
    /// @param messageId Unique identifier of the delivered message.
    /// @param srcChainId Source blockchain domain identifier.
    /// @param receiver Target recipient address that received the message.
    event MessageReceived(bytes32 indexed messageId, uint64 indexed srcChainId, address indexed receiver);

    /// @notice Emitted for each distinct adapter delivery of a message on the destination chain.
    /// @param messageId Unique identifier of the message being delivered.
    /// @param adapter Address of the adapter that contributed this delivery vote.
    /// @param count Number of distinct adapter deliveries recorded so far.
    /// @param threshold Quorum threshold required before execution.
    event MessageDeliveryProgress(bytes32 indexed messageId, address indexed adapter, uint8 count, uint8 threshold);

    /// @notice Emitted when a delivered message is executed on the destination chain.
    /// @param messageId Unique identifier of the executed message.
    /// @param srcChainId Source blockchain domain identifier.
    /// @param success Flag indicating whether the execution succeeded.
    /// @param returnDataHash Keccak256 hash of the return data from execution.
    event MessageExecuted(bytes32 indexed messageId, uint64 indexed srcChainId, bool success, bytes32 returnDataHash);

    /// @notice Emitted when an execution acknowledgment is received from the destination chain.
    /// @param messageId Unique identifier of the acknowledged message.
    /// @param success Flag indicating whether the execution was successful on destination.
    event MessageAcknowledged(bytes32 indexed messageId, bool success);

    /// @notice Emitted when a message is retried via a different adapter.
    /// @param messageId Unique identifier of the retried message.
    /// @param adapter Address of the new adapter attempting to relay this message.
    event MessageRetried(bytes32 indexed messageId, address indexed adapter);

    /// @notice Sends a cross-chain message to a destination chain via a single adapter (1-of-1 quorum).
    /// @dev Encodes the message, assigns a monotonically incrementing nonce, computes the message ID,
    /// and delegates to the specified adapter for relay. Emits MessageSent and MessageDispatched events.
    /// @param dstChainId Destination blockchain domain identifier.
    /// @param receiver Target recipient contract address on the destination chain.
    /// @param payload Arbitrary message data byte payload to transmit.
    /// @param adapter Address of the adapter contract responsible for relaying this message.
    /// @return messageId The unique deterministic identifier of the sent message.
    function sendMessage(uint64 dstChainId, address receiver, bytes calldata payload, address adapter)
        external
        payable
        returns (bytes32 messageId);

    /// @notice Sends one logical cross-chain message through multiple adapters with an M-of-N delivery quorum.
    /// @dev All adapters relay the same encoded message (same messageId); the destination router executes
    /// the receiver only after `threshold` distinct allowed adapters have delivered it. Fees are paid per
    /// adapter and their sum must equal msg.value exactly. Emits MessageSent per adapter and
    /// MessageDispatched once.
    /// @param dstChainId Destination blockchain domain identifier.
    /// @param receiver Target recipient contract address on the destination chain.
    /// @param payload Arbitrary message data byte payload to transmit.
    /// @param adapters Distinct allowed adapter addresses to relay through (max 8).
    /// @param threshold Number of distinct adapter deliveries required before execution (1..adapters.length).
    /// @param fees Per-adapter fee amounts; fees[i] is forwarded to adapters[i]; sum must equal msg.value.
    /// @return messageId The unique deterministic identifier of the sent message.
    function sendMessage(
        uint64 dstChainId,
        address receiver,
        bytes calldata payload,
        address[] calldata adapters,
        uint8 threshold,
        uint256[] calldata fees
    ) external payable returns (bytes32 messageId);

    /// @notice Retries sending a previously sent message via a different adapter.
    /// @dev Permissionless: anyone may re-transmit a message that is registered as Sent on this router,
    /// paying the adapter fee themselves. Only the exact original bytes can be replayed (the message ID
    /// must match a Sent record) and destination-side idempotency makes duplicate deliveries safe. This
    /// enables keeper-driven automatic failover without additional role plumbing.
    /// @param message The original Message struct to retry, including sender, receiver, payload, and nonce.
    /// @param adapter Address of the new adapter to attempt relay through this time.
    function retryMessage(MessageLib.Message calldata message, address adapter) external payable;

    /// @notice Delivers a cross-chain message on the destination chain.
    /// @dev Callable only by allowed adapters. Each allowed adapter contributes exactly one delivery vote
    /// per messageId (a repeat delivery from the same adapter reverts). The receiver is executed exactly
    /// once, when the vote count reaches the message's quorum threshold; late votes after execution are
    /// accepted silently. Reverts with WrongDestinationChain if the message is addressed to another chain.
    /// @param message The Message struct to deliver, containing source chain, destination chain, sender, receiver, and payload.
    function deliver(MessageLib.Message calldata message) external;

    /// @notice Acknowledges successful execution of a message on the destination chain with M-of-N keeper signatures.
    /// @dev Verifies exactly `ackThreshold` signatures over the digest:
    /// digest = keccak256(abi.encode(receipt.messageId, receipt.dstChainId, receipt.success, receipt.returnDataHash)),
    /// wrapped as an EIP-191 personal message via Solady's ECDSA.toEthSignedMessageHash().
    /// Signatures must be ordered by strictly ascending recovered signer address (this enforces uniqueness)
    /// and every recovered signer must be a configured keeper.
    /// @param receipt The Receipt struct containing messageId, dstChainId, success flag, and returnDataHash.
    /// @param signatures EIP-191 eth_sign signatures from distinct keepers, sorted by ascending signer address.
    function acknowledge(MessageLib.Receipt calldata receipt, bytes[] calldata signatures) external;

    /// @notice Queries the current status of a cross-chain message.
    /// @param messageId The unique identifier of the message to query.
    /// @return The MessageStatus enum value (None, Sent, Delivered, or Acknowledged).
    function statusOf(bytes32 messageId) external view returns (MessageStatus);

    /// @notice Queries the number of distinct adapter deliveries recorded for a message on this chain.
    /// @param messageId The unique identifier of the message to query.
    /// @return The count of distinct allowed adapters that have delivered this message.
    function deliveryCountOf(bytes32 messageId) external view returns (uint8);

    /// @notice Retrieves the execution receipt for a delivered message.
    /// @param messageId The unique identifier of the message to query.
    /// @return The Receipt struct containing execution results and metadata for the message.
    function receiptOf(bytes32 messageId) external view returns (MessageLib.Receipt memory);
}
