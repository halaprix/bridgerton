// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {ICCIPRouterClient, EVM2AnyMessage} from "../../src/adapters/CCIPAdapter.sol";

/// @title MockCCIPRouter
/// @notice Mock implementation of Chainlink CCIP Router for testing CCIPAdapter.
contract MockCCIPRouter is ICCIPRouterClient {
    /// @notice Recorded destination chain selector from last ccipSend call.
    uint64 public lastSelector;

    /// @notice Recorded receiver bytes from last ccipSend call.
    bytes public lastReceiver;

    /// @notice Recorded data bytes from last ccipSend call.
    bytes public lastData;

    /// @notice Recorded fee token address from last ccipSend call.
    address public lastFeeToken;

    /// @notice Recorded msg.value forwarded in last ccipSend call.
    uint256 public lastValue;

    /// @notice Message ID to return on ccipSend calls.
    bytes32 public nextMessageId = bytes32(uint256(1));

    /// @notice Fee amount to return on getFee calls.
    uint256 public feeToReturn = 0.005 ether;

    /// @notice Records outbound CCIP message payload and returns a mock message ID.
    /// @param destinationChainSelector CCIP chain selector of target network.
    /// @param message Cross-chain message struct containing receiver, data, and tokens.
    /// @return Mock bytes32 message identifier.
    function ccipSend(uint64 destinationChainSelector, EVM2AnyMessage calldata message)
        external
        payable
        override
        returns (bytes32)
    {
        lastSelector = destinationChainSelector;
        lastReceiver = message.receiver;
        lastData = message.data;
        lastFeeToken = message.feeToken;
        lastValue = msg.value;
        return nextMessageId;
    }

    /// @notice Returns mock fee estimation for CCIP transport.
    /// @param destinationChainSelector CCIP chain selector of target network.
    /// @param message Cross-chain message payload.
    /// @return Estimated fee in native gas token.
    function getFee(uint64 destinationChainSelector, EVM2AnyMessage calldata message)
        external
        view
        override
        returns (uint256)
    {
        return feeToReturn;
    }
}
