// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import { IBridgertonReceiver } from "../../src/interfaces/IBridgertonReceiver.sol";

/// @title MockReceiver
/// @notice Mock implementation of IBridgertonReceiver for testing Router message delivery.
contract MockReceiver is IBridgertonReceiver {
    bytes32 public lastMessageId;
    uint64 public lastSrcChainId;
    address public lastSender;
    bytes public lastPayload;
    bool public shouldRevert;

    /// @notice Sets whether onBridgertonMessage should revert.
    /// @param _shouldRevert True if the mock receiver should revert, false otherwise.
    function setShouldRevert(bool _shouldRevert) external {
        shouldRevert = _shouldRevert;
    }

    /// @notice Called by the Router when delivering a cross-chain message.
    /// @param messageId Unique identifier of the message.
    /// @param srcChainId Canonical EVM chain ID from which message originated.
    /// @param sender Address of contract that sent the message.
    /// @param payload Application payload.
    /// @return ABI-encoded "ok" string or reverts if shouldRevert is true.
    function onBridgertonMessage(
        bytes32 messageId,
        uint64 srcChainId,
        address sender,
        bytes calldata payload
    ) external override returns (bytes memory) {
        if (shouldRevert) {
            revert("MockReceiver: execution reverted");
        }
        lastMessageId = messageId;
        lastSrcChainId = srcChainId;
        lastSender = sender;
        lastPayload = payload;
        return abi.encode("ok");
    }
}
