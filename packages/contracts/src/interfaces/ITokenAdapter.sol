// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @title ITokenAdapter
/// @notice Reserved extension point for cross-chain token transfers.
/// This interface is unimplemented in V1 of the Bridgerton framework and exists solely to
/// reserve the function signature and extension point for future versions that will support
/// direct token bridging. Callers should not expect this interface to be functional in V1.
interface ITokenAdapter {
    /// @notice Sends tokens to a recipient on a destination chain.
    /// @dev This function is NOT implemented in V1. It is reserved for future token transfer
    /// functionality. Implementations in future versions will handle token wrapping, burning,
    /// or locking on the source chain and minting or unlocking on the destination chain,
    /// depending on the bridging strategy employed by the adapter.
    /// @param dstChainId The canonical EVM chain ID of the destination chain
    /// @param token The address of the token to be transferred on the source chain
    /// @param amount The amount of tokens to transfer
    /// @param recipient The address to receive the tokens on the destination chain
    /// @param data Additional data to be passed to the destination chain (e.g., for custom logic)
    function sendToken(
        uint64 dstChainId,
        address token,
        uint256 amount,
        address recipient,
        bytes calldata data
    ) external payable;
}
