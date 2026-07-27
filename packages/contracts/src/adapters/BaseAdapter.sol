// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {IMessageAdapter} from "../interfaces/IMessageAdapter.sol";
import {IRouter} from "../interfaces/IRouter.sol";
import {MessageLib} from "../libraries/MessageLib.sol";
import {Ownable} from "solady/auth/Ownable.sol";

/// @title BaseAdapter
/// @notice Abstract base class for Bridgerton cross-chain message transport adapters.
/// @dev Provides router access control, trusted remote adapter management, and delivery helper primitives.
abstract contract BaseAdapter is IMessageAdapter, Ownable {
    /// @notice Local Bridgerton router contract instance.
    IRouter public immutable router;

    /// @notice Mapping from chain ID to trusted remote adapter (bytes32 to accommodate non-EVM addresses).
    mapping(uint64 => bytes32) public remoteAdapters;

    /// @notice Thrown when caller is not the local router.
    error NotRouter();

    /// @notice Thrown when a remote adapter is not configured for a given destination chain.
    /// @param chainId Destination chain ID missing remote configuration.
    error RemoteNotConfigured(uint64 chainId);

    /// @notice Thrown when a claimed remote adapter origin is untrusted or unconfigured.
    error UntrustedRemote();

    /// @notice Thrown when the payload's claimed source chain does not match the adapter-verified transport source chain.
    /// @param claimed Source chain ID claimed by the decoded message payload.
    /// @param verified Source chain ID verified by the adapter's transport-level origin check.
    error SourceChainMismatch(uint64 claimed, uint64 verified);

    /// @notice Emitted when a trusted remote adapter address is set for a chain ID.
    /// @param chainId Target chain domain identifier.
    /// @param remote Remote adapter address formatted as bytes32.
    event RemoteSet(uint64 indexed chainId, bytes32 remote);

    /// @notice Constructs the BaseAdapter instance and initializes ownership.
    /// @param router_ Address of the local Router contract.
    /// @param owner_ Address designated as initial contract owner.
    constructor(address router_, address owner_) {
        router = IRouter(router_);
        _initializeOwner(owner_);
    }

    /// @notice Reverts if caller is not the local router contract.
    modifier onlyRouter() {
        if (msg.sender != address(router)) revert NotRouter();
        _;
    }

    /// @notice Configures the trusted remote adapter address for a target chain ID.
    /// @dev Only callable by contract owner. Emits RemoteSet event.
    /// @param chainId Target chain domain identifier.
    /// @param remote Remote adapter address padded or cast to bytes32.
    function setRemote(uint64 chainId, bytes32 remote) external onlyOwner {
        remoteAdapters[chainId] = remote;
        emit RemoteSet(chainId, remote);
    }

    /// @notice Sends an encoded message to a destination chain via the concrete adapter transport.
    /// @dev Callable ONLY by the router contract. Reverts if remote adapter is not configured.
    /// @param dstChainId Target destination chain domain identifier.
    /// @param encodedMessage ABI-encoded MessageLib.Message payload.
    function sendMessage(uint64 dstChainId, bytes calldata encodedMessage) external payable onlyRouter {
        if (remoteAdapters[dstChainId] == bytes32(0)) revert RemoteNotConfigured(dstChainId);
        _transport(dstChainId, encodedMessage);
    }

    /// @dev Protocol-specific outbound transport logic implemented by concrete adapter subclasses.
    /// @param dstChainId Target destination chain domain identifier.
    /// @param encodedMessage ABI-encoded MessageLib.Message payload.
    function _transport(uint64 dstChainId, bytes calldata encodedMessage) internal virtual;

    /// @dev Concrete adapters call this from their inbound protocol callback after verifying
    /// caller endpoint authorization and checking the remote origin against remoteAdapters[srcChainId].
    /// Binds the adapter-verified transport source domain to the payload's claimed source domain so a
    /// compromised or misconfigured bridge lane for one chain cannot deliver a message claiming to originate
    /// from a different chain.
    /// @param verifiedSrcChainId Source chain domain identifier verified via the transport-level origin check.
    /// @param encodedMessage ABI-encoded MessageLib.Message payload.
    function _deliverToRouter(uint64 verifiedSrcChainId, bytes memory encodedMessage) internal {
        MessageLib.Message memory m = MessageLib.decode(encodedMessage);
        if (m.srcChainId != verifiedSrcChainId) revert SourceChainMismatch(m.srcChainId, verifiedSrcChainId);
        router.deliver(m);
    }

    /// @dev Helper for concrete adapters: checks a claimed origin address against the stored trusted remote adapter.
    /// @param srcChainId Source chain domain identifier.
    /// @param claimed Origin address presented by incoming protocol callback.
    function _checkRemote(uint64 srcChainId, bytes32 claimed) internal view {
        if (claimed == bytes32(0) || claimed != remoteAdapters[srcChainId]) revert UntrustedRemote();
    }
}
