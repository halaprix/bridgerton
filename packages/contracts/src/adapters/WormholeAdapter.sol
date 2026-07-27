// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {BaseAdapter} from "./BaseAdapter.sol";

/// @notice Minimal interface for Wormhole automatic relayer.
interface IWormholeRelayer {
    /// @notice Sends a payload to an EVM contract on a target chain.
    /// @param targetChain Wormhole chain identifier of target network.
    /// @param targetAddress Address of recipient contract on target chain.
    /// @param payload Arbitrary byte payload to transport.
    /// @param receiverValue Additional native gas token amount to send to target address.
    /// @param gasLimit Gas limit for transaction execution on target chain.
    /// @return sequence Wormhole message sequence number.
    function sendPayloadToEvm(
        uint16 targetChain,
        address targetAddress,
        bytes memory payload,
        uint256 receiverValue,
        uint256 gasLimit
    ) external payable returns (uint64 sequence);

    /// @notice Quotes the delivery cost in native token for EVM execution.
    /// @param targetChain Wormhole chain identifier of target network.
    /// @param receiverValue Additional native gas token amount requested for target address.
    /// @param gasLimit Gas limit for transaction execution on target chain.
    /// @return nativePriceQuote Quoted delivery price in source chain native token.
    /// @return targetChainRefundPerGasUnused Estimated refund per unused gas unit on target chain.
    function quoteEVMDeliveryPrice(uint16 targetChain, uint256 receiverValue, uint256 gasLimit)
        external
        view
        returns (uint256 nativePriceQuote, uint256 targetChainRefundPerGasUnused);
}

/// @title WormholeAdapter
/// @notice Cross-chain message transport adapter using Wormhole automatic relayer.
/// @dev Manages mapping between Bridgerton canonical chain IDs and Wormhole chain IDs.
contract WormholeAdapter is BaseAdapter {
    /// @notice Instance of the external Wormhole relayer contract.
    IWormholeRelayer public immutable relayer;

    /// @notice Default gas limit allocated for remote message execution.
    uint256 public constant GAS_LIMIT = 300_000;

    /// @notice Mapping from Bridgerton canonical chain ID to Wormhole chain ID.
    mapping(uint64 => uint16) public chainToWormhole;

    /// @notice Mapping from Wormhole chain ID to Bridgerton canonical chain ID.
    mapping(uint16 => uint64) public wormholeToChain;

    /// @notice Thrown when a lane mapping for a given chain is not configured.
    /// @param chainId Canonical or Wormhole chain ID missing configuration.
    error LaneNotConfigured(uint64 chainId);

    /// @notice Thrown when inbound caller is not the designated Wormhole relayer.
    error NotEndpoint();

    /// @notice Emitted when a bidirectional lane mapping is configured.
    /// @param chainId Bridgerton canonical chain identifier.
    /// @param whChainId Wormhole chain identifier.
    event LaneSet(uint64 indexed chainId, uint16 indexed whChainId);

    /// @notice Emitted when a message is dispatched via Wormhole for observability and message correlation.
    /// @param encodedMessageHash Keccak256 hash of the encoded message for vendor-agnostic correlation.
    /// @param sequence Wormhole message sequence number returned by the relayer.
    event WormholeDispatched(bytes32 indexed encodedMessageHash, uint64 sequence);

    /// @notice Constructs the WormholeAdapter instance.
    /// @param router_ Address of local Bridgerton Router.
    /// @param relayer_ Address of Wormhole Relayer contract.
    /// @param owner_ Address designated as initial owner.
    constructor(address router_, address relayer_, address owner_) BaseAdapter(router_, owner_) {
        relayer = IWormholeRelayer(relayer_);
    }

    /// @notice Configures bidirectional chain ID lane mapping between Bridgerton and Wormhole.
    /// @dev Only callable by owner. Emits LaneSet event.
    /// @param chainId Bridgerton canonical chain identifier.
    /// @param whChainId Wormhole protocol chain identifier.
    function setLane(uint64 chainId, uint16 whChainId) external onlyOwner {
        chainToWormhole[chainId] = whChainId;
        wormholeToChain[whChainId] = chainId;
        emit LaneSet(chainId, whChainId);
    }

    /// @dev Protocol-specific outbound transport logic overriding BaseAdapter._transport.
    /// @param dstChainId Target Bridgerton destination chain domain identifier.
    /// @param encodedMessage ABI-encoded MessageLib.Message payload.
    function _transport(uint64 dstChainId, bytes calldata encodedMessage) internal override {
        uint16 whChain = chainToWormhole[dstChainId];
        if (whChain == 0) revert LaneNotConfigured(dstChainId);

        address target = address(uint160(uint256(remoteAdapters[dstChainId])));
        uint64 sequence = relayer.sendPayloadToEvm{value: msg.value}(whChain, target, encodedMessage, 0, GAS_LIMIT);
        emit WormholeDispatched(keccak256(encodedMessage), sequence);
    }

    /// @notice Estimates native token fee required to send a payload to destination chain.
    /// @dev Delegates fee estimation to Wormhole relayer's quoteEVMDeliveryPrice.
    /// @param dstChainId Bridgerton destination chain domain identifier.
    /// @return Estimated fee in native gas tokens.
    function estimateFee(uint64 dstChainId, bytes calldata) external view override returns (uint256) {
        (uint256 fee,) = relayer.quoteEVMDeliveryPrice(chainToWormhole[dstChainId], 0, GAS_LIMIT);
        return fee;
    }

    /// @notice Entry point for Wormhole Relayer inbound message delivery callback.
    /// @dev Reverts if caller is not relayer or if lane/remote origin verification fails.
    /// @param payload ABI-encoded MessageLib.Message bytes.
    /// @param sourceAddress Trusted remote adapter address on source chain formatted as bytes32.
    /// @param sourceChain Wormhole source chain identifier.
    function receiveWormholeMessages(
        bytes memory payload,
        bytes[] memory,
        /* additionalMessages */
        bytes32 sourceAddress,
        uint16 sourceChain,
        bytes32 /* deliveryHash */
    ) external payable {
        if (msg.sender != address(relayer)) revert NotEndpoint();

        uint64 srcChainId = wormholeToChain[sourceChain];
        if (srcChainId == 0) revert LaneNotConfigured(uint64(sourceChain));

        _checkRemote(srcChainId, sourceAddress);
        _deliverToRouter(srcChainId, payload);
    }
}
