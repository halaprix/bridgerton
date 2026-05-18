// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import { IMessageAdapter } from "../../src/interfaces/IMessageAdapter.sol";

/// @title MockAdapter
/// @notice Mock implementation of IMessageAdapter for testing the Router contract.
contract MockAdapter is IMessageAdapter {
    uint64 public lastDstChainId;
    bytes public lastMessage;
    uint256 public callCount;
    uint256 public lastValue;

    /// @notice Sends an encoded message to a destination chain.
    /// @param dstChainId Destination blockchain domain identifier.
    /// @param encodedMessage The abi-encoded MessageLib.Message payload.
    function sendMessage(uint64 dstChainId, bytes calldata encodedMessage) external payable override {
        lastDstChainId = dstChainId;
        lastMessage = encodedMessage;
        callCount++;
        lastValue = msg.value;
    }

    /// @notice Estimates the fee required to send a message to a destination chain.
    /// @param dstChainId Destination blockchain domain identifier.
    /// @param encodedMessage The abi-encoded MessageLib.Message payload.
    /// @return Estimated fee in native gas token.
    function estimateFee(uint64 dstChainId, bytes calldata encodedMessage) external pure override returns (uint256) {
        dstChainId;
        encodedMessage;
        return 0.01 ether;
    }
}
