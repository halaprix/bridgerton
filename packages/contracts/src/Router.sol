// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import { IRouter } from "./interfaces/IRouter.sol";
import { IMessageAdapter } from "./interfaces/IMessageAdapter.sol";
import { MessageLib, MessageStatus } from "./libraries/MessageLib.sol";
import { Ownable } from "solady/auth/Ownable.sol";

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

    /// @notice Thrown when invoking a stub function reserved for follow-up implementation.
    error NotImplemented();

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
    function sendMessage(
        uint64 dstChainId,
        address receiver,
        bytes calldata payload,
        address adapter
    ) external payable override returns (bytes32 messageId) {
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
    /// @dev implemented in a follow-up
    function retryMessage(MessageLib.Message calldata, address) external payable override {
        revert NotImplemented();
    }

    /// @notice Delivers a cross-chain message on the destination chain.
    /// @dev implemented in a follow-up
    function deliver(MessageLib.Message calldata) external pure override {
        revert NotImplemented();
    }

    /// @notice Acknowledges execution of a delivered cross-chain message.
    /// @dev implemented in a follow-up
    function acknowledge(MessageLib.Receipt calldata, bytes calldata) external pure override {
        revert NotImplemented();
    }

    /// @notice Retrieves execution receipt for a delivered message.
    /// @dev implemented in a follow-up
    function receiptOf(bytes32) external pure override returns (MessageLib.Receipt memory) {
        revert NotImplemented();
    }
}
