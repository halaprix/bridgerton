// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @title IMessageAdapter
/// @notice Thin byte-transport interface for cross-chain message adapters.
/// Adapters are protocol-specific wrappers that handle the mechanics of sending encoded messages
/// to remote chains. Each adapter is responsible for mapping canonical EVM chain IDs to its
/// protocol's internal lane IDs and managing fee estimation and message delivery.
interface IMessageAdapter {
    /// @notice Sends an encoded message to a destination chain.
    /// @dev This function is callable ONLY by the local Router contract. The Router is responsible
    /// for enforcing this restriction. The adapter treats the encodedMessage as an opaque byte string
    /// and does not decode or validate its contents—this is the Router's responsibility.
    /// The adapter maps the canonical dstChainId to its protocol-specific lane ID internally.
    /// @param dstChainId The canonical EVM chain ID of the destination chain
    /// @param encodedMessage The abi-encoded MessageLib.Message payload to be delivered
    function sendMessage(uint64 dstChainId, bytes calldata encodedMessage) external payable;

    /// @notice Estimates the fee required to send a message to a destination chain.
    /// @dev This function provides a quote for the cost of calling sendMessage with the given
    /// parameters. The fee estimation should account for protocol-specific costs including
    /// network fees, oracle costs, and any other overhead. The returned fee is denominated
    /// in the native gas token of the source chain.
    /// @param dstChainId The canonical EVM chain ID of the destination chain
    /// @param encodedMessage The abi-encoded MessageLib.Message payload for which to estimate the fee
    /// @return The estimated fee in the native token of the source chain
    function estimateFee(uint64 dstChainId, bytes calldata encodedMessage) external view returns (uint256);
}
