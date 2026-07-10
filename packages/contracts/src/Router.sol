// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {IRouter} from "./interfaces/IRouter.sol";
import {IMessageAdapter} from "./interfaces/IMessageAdapter.sol";
import {IBridgertonReceiver} from "./interfaces/IBridgertonReceiver.sol";
import {MessageLib, MessageStatus} from "./libraries/MessageLib.sol";
import {Ownable} from "solady/auth/Ownable.sol";
import {ECDSA} from "solady/utils/ECDSA.sol";

/// @title Router
/// @notice Core router contract for sending cross-chain messages in the Bridgerton framework.
/// @dev Manages adapter authorization, message nonce assignment, and outbound message dispatching.
contract Router is IRouter, Ownable {
    /// @notice Canonical chain ID of the local network domain.
    uint64 public immutable localChainId;

    /// @notice Trusted keeper address authorized to acknowledge execution receipts.
    address public keeper;

    /// @notice Monotonically incrementing global message sequence nonce.
    uint64 public nonce;

    /// @notice Mapping tracking message status by message ID.
    mapping(bytes32 => MessageStatus) internal _status;

    /// @notice Mapping tracking execution receipts by message ID.
    mapping(bytes32 => MessageLib.Receipt) internal _receipts;

    /// @notice Mapping tracking authorized message adapters.
    mapping(address => bool) public allowedAdapters;

    /// @notice Thrown when an unauthorized adapter address is used to send a message.
    error AdapterNotAllowed();

    /// @notice Thrown when caller is not the original message sender.
    error NotSender();

    /// @notice Thrown when invoking a stub function reserved for follow-up implementation.
    error NotImplemented();

    /// @notice Thrown when a message delivery is attempted for an already delivered message ID.
    error AlreadyDelivered();

    /// @notice Thrown when attempting an action on a message with an invalid status.
    error InvalidStatus();

    /// @notice Thrown when an acknowledgment signature does not match the designated keeper.
    error InvalidKeeperSignature();

    /// @notice Thrown when a message delivery is attempted for a destination chain other than localChainId.
    error WrongDestinationChain();

    /// @notice Emitted when an adapter's authorization status is updated.
    /// @param adapter Address of the message adapter.
    /// @param allowed True if adapter is authorized, false otherwise.
    event AdapterSet(address indexed adapter, bool allowed);

    /// @notice Emitted when the router keeper address is updated.
    /// @param keeper Address of the new trusted keeper.
    event KeeperSet(address indexed keeper);

    /// @notice Constructs the Router contract and initializes ownership and chain parameter settings.
    /// @param chainId_ Canonical EVM chain ID of the local deployment network.
    /// @param owner_ Address designated as initial contract owner.
    /// @param keeper_ Address designated as trusted keeper for receipts.
    constructor(uint64 chainId_, address owner_, address keeper_) {
        _initializeOwner(owner_);
        localChainId = chainId_;
        keeper = keeper_;
    }

    /// @notice Configures authorization for a cross-chain message adapter.
    /// @dev Only callable by contract owner. Emits AdapterSet event.
    /// @param adapter Address of adapter contract.
    /// @param allowed True to grant authorization, false to revoke.
    function setAdapter(address adapter, bool allowed) external onlyOwner {
        allowedAdapters[adapter] = allowed;
        emit AdapterSet(adapter, allowed);
    }

    /// @notice Updates the trusted keeper address.
    /// @dev Only callable by contract owner. Emits KeeperSet event.
    /// @param keeper_ Address of the new trusted keeper.
    function setKeeper(address keeper_) external onlyOwner {
        keeper = keeper_;
        emit KeeperSet(keeper_);
    }

    /// @notice Sends a cross-chain message to a destination chain via a specified adapter.
    /// @dev Encodes message, assigns incremented nonce, sets status to Sent, and calls adapter.sendMessage.
    /// @param dstChainId Canonical destination network chain identifier.
    /// @param receiver Target contract address on the destination network.
    /// @param payload Opaque byte string to send to receiver.
    /// @param adapter Address of authorized adapter to route message through.
    /// @return messageId Deterministic 32-byte hash identifying the message.
    function sendMessage(uint64 dstChainId, address receiver, bytes calldata payload, address adapter)
        external
        payable
        override
        returns (bytes32 messageId)
    {
        if (!allowedAdapters[adapter]) {
            revert AdapterNotAllowed();
        }

        MessageLib.Message memory m = MessageLib.Message({
            srcChainId: localChainId,
            dstChainId: dstChainId,
            sender: msg.sender,
            receiver: receiver,
            nonce: ++nonce,
            payload: payload
        });

        messageId = MessageLib.id(m);
        _status[messageId] = MessageStatus.Sent;

        IMessageAdapter(adapter).sendMessage{value: msg.value}(dstChainId, MessageLib.encode(m));

        emit MessageSent(messageId, dstChainId, msg.sender, receiver, adapter, m.nonce);
        return messageId;
    }

    /// @notice Queries the current lifecycle status of a cross-chain message.
    /// @param messageId Unique identifier of target message.
    /// @return Current status of message (None, Sent, Delivered, Acknowledged).
    function statusOf(bytes32 messageId) external view override returns (MessageStatus) {
        return _status[messageId];
    }

    /// @notice Retries sending a cross-chain message using a new adapter.
    /// @dev Only callable by the original sender of the message. The message must be in Sent status
    /// (not yet acknowledged). The same messageId is re-sent, potentially through a different allowed adapter.
    /// Destination-side idempotency ensures that duplicate deliveries are safely handled.
    /// @param m The original Message struct to retry, including sender, receiver, payload, and nonce.
    /// @param adapter Address of the new adapter to attempt relay through this time.
    function retryMessage(MessageLib.Message calldata m, address adapter) external payable override {
        bytes32 id = MessageLib.id(m);
        if (_status[id] != MessageStatus.Sent) revert InvalidStatus();
        if (m.sender != msg.sender) revert NotSender();
        if (!allowedAdapters[adapter]) revert AdapterNotAllowed();

        IMessageAdapter(adapter).sendMessage{value: msg.value}(m.dstChainId, MessageLib.encode(m));

        emit MessageRetried(id, adapter);
    }

    /// @notice Delivers a cross-chain message on the destination chain.
    /// @dev Callable only by allowed adapters. Idempotent: reverts if the messageId has already been delivered.
    /// Reverts with WrongDestinationChain if message is addressed to another chain.
    /// Decodes the message and executes it on the receiver contract, then emits MessageReceived and MessageExecuted.
    /// @param m The Message struct to deliver, containing source chain, destination chain, sender, receiver, and payload.
    function deliver(MessageLib.Message calldata m) external override {
        if (!allowedAdapters[msg.sender]) {
            revert AdapterNotAllowed();
        }
        if (m.dstChainId != localChainId) {
            revert WrongDestinationChain();
        }

        bytes32 id = MessageLib.id(m);
        if (_status[id] != MessageStatus.None) {
            revert AlreadyDelivered();
        }

        _status[id] = MessageStatus.Delivered;
        emit MessageReceived(id, m.srcChainId, m.receiver);

        bool success;
        bytes32 rdh;

        try IBridgertonReceiver(m.receiver).onBridgertonMessage(id, m.srcChainId, m.sender, m.payload) returns (
            bytes memory ret
        ) {
            success = true;
            rdh = keccak256(ret);
        } catch {
            success = false;
            rdh = bytes32(0);
        }

        _receipts[id] =
            MessageLib.Receipt({messageId: id, dstChainId: localChainId, success: success, returnDataHash: rdh});

        emit MessageExecuted(id, success, rdh);
    }

    /// @notice Acknowledges execution of a delivered cross-chain message.
    /// @dev Verifies a signature from the router's trusted keeper over the receipt digest.
    /// Updates message status to Acknowledged and stores the receipt. Emits MessageAcknowledged event.
    /// @param r The Receipt struct containing messageId, dstChainId, success flag, and returnDataHash.
    /// @param signature The EIP-191 eth_sign signature proving keeper authorization of this receipt.
    function acknowledge(MessageLib.Receipt calldata r, bytes calldata signature) external override {
        bytes32 id = r.messageId;
        if (_status[id] != MessageStatus.Sent) {
            revert InvalidStatus();
        }

        bytes32 digest = MessageLib.receiptDigest(r);
        address signer = ECDSA.recover(ECDSA.toEthSignedMessageHash(digest), signature);
        if (signer != keeper) {
            revert InvalidKeeperSignature();
        }

        _status[id] = MessageStatus.Acknowledged;
        _receipts[id] = r;

        emit MessageAcknowledged(id, r.success);
    }

    /// @notice Retrieves execution receipt for a delivered message.
    /// @param id The unique identifier of the message to query.
    /// @return The Receipt struct containing execution results and metadata for the message.
    function receiptOf(bytes32 id) external view override returns (MessageLib.Receipt memory) {
        return _receipts[id];
    }
}
