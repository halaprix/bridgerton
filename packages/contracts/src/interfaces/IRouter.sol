// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {MessageLib, MessageStatus} from "../libraries/MessageLib.sol";

/// @title IRouter
/// @notice Interface for the Bridgerton cross-chain message router.
/// @dev Defines canonical entry points for sending, delivering, acknowledging, and retrying cross-chain messages.
interface IRouter {
    /// @notice Emitted when a cross-chain message is successfully sent.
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

    /// @notice Emitted when a cross-chain message is successfully delivered on the destination chain.
    /// @param messageId Unique identifier of the delivered message.
    /// @param srcChainId Source blockchain domain identifier.
    /// @param receiver Target recipient address that received the message.
    event MessageReceived(bytes32 indexed messageId, uint64 indexed srcChainId, address indexed receiver);

    /// @notice Emitted when a delivered message is executed on the destination chain.
    /// @param messageId Unique identifier of the executed message.
    /// @param success Flag indicating whether the execution succeeded.
    /// @param returnDataHash Keccak256 hash of the return data from execution.
    event MessageExecuted(bytes32 indexed messageId, bool success, bytes32 returnDataHash);

    /// @notice Emitted when an execution acknowledgment is received from the destination chain.
    /// @param messageId Unique identifier of the acknowledged message.
    /// @param success Flag indicating whether the execution was successful on destination.
    event MessageAcknowledged(bytes32 indexed messageId, bool success);

    /// @notice Emitted when a message is retried via a different adapter.
    /// @param messageId Unique identifier of the retried message.
    /// @param adapter Address of the new adapter attempting to relay this message.
    event MessageRetried(bytes32 indexed messageId, address indexed adapter);

    /// @notice Sends a cross-chain message to a destination chain.
    /// @dev Encodes the message, assigns a monotonically incrementing nonce, computes the message ID,
    /// and delegates to the specified adapter for relay. Emits MessageSent event.
    /// @param dstChainId Destination blockchain domain identifier.
    /// @param receiver Target recipient contract address on the destination chain.
    /// @param payload Arbitrary message data byte payload to transmit.
    /// @param adapter Address of the adapter contract responsible for relaying this message.
    /// @return messageId The unique deterministic identifier of the sent message.
    function sendMessage(uint64 dstChainId, address receiver, bytes calldata payload, address adapter)
        external
        payable
        returns (bytes32 messageId);

    /// @notice Retries sending a previously sent message via a different adapter.
    /// @dev Only callable by the original sender of the message. The message must be in Sent status
    /// (not yet acknowledged). The same messageId is re-sent, potentially through a different allowed adapter.
    /// Destination-side idempotency ensures that duplicate deliveries are safely handled.
    /// @param message The original Message struct to retry, including sender, receiver, payload, and nonce.
    /// @param adapter Address of the new adapter to attempt relay through this time.
    function retryMessage(MessageLib.Message calldata message, address adapter) external payable;

    /// @notice Delivers a cross-chain message on the destination chain.
    /// @dev Callable only by allowed adapters. Idempotent: reverts if the messageId has already been delivered.
    /// Reverts with WrongDestinationChain if message is addressed to another chain.
    /// Decodes the message and executes it on the receiver contract, then emits MessageReceived and MessageExecuted.
    /// @param message The Message struct to deliver, containing source chain, destination chain, sender, receiver, and payload.
    function deliver(MessageLib.Message calldata message) external;

    /// @notice Acknowledges successful execution of a message on the destination chain.
    /// @dev Verifies a signature from the router's trusted keeper. The signature must be over the digest:
    /// digest = keccak256(abi.encode(receipt.messageId, receipt.dstChainId, receipt.success, receipt.returnDataHash)),
    /// wrapped as an EIP-191 personal message via Solady's ECDSA.toEthSignedMessageHash().
    /// The signer recovered from the signature must match the trusted keeper.
    /// @param receipt The Receipt struct containing messageId, dstChainId, success flag, and returnDataHash.
    /// @param signature The EIP-191 eth_sign signature proving keeper authorization of this receipt.
    function acknowledge(MessageLib.Receipt calldata receipt, bytes calldata signature) external;

    /// @notice Queries the current status of a cross-chain message.
    /// @param messageId The unique identifier of the message to query.
    /// @return The MessageStatus enum value (None, Sent, Delivered, or Acknowledged).
    function statusOf(bytes32 messageId) external view returns (MessageStatus);

    /// @notice Retrieves the execution receipt for a delivered message.
    /// @param messageId The unique identifier of the message to query.
    /// @return The Receipt struct containing execution results and metadata for the message.
    function receiptOf(bytes32 messageId) external view returns (MessageLib.Receipt memory);
}
