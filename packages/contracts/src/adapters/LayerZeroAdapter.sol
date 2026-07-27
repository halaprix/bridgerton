// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {BaseAdapter} from "./BaseAdapter.sol";

/// @notice LayerZero V2 messaging parameters payload structure.
/// @param dstEid Destination endpoint ID.
/// @param receiver Remote receiver address formatted as bytes32.
/// @param message Raw message payload bytes.
/// @param options Execution option bytes for LayerZero executor.
/// @param payInLzToken Flag indicating whether fee is paid in ZRO/LZ token.
struct MessagingParams {
    uint32 dstEid;
    bytes32 receiver;
    bytes message;
    bytes options;
    bool payInLzToken;
}

/// @notice LayerZero V2 messaging fee structure.
/// @param nativeFee Required fee amount in native gas tokens.
/// @param lzTokenFee Required fee amount in ZRO/LZ tokens.
struct MessagingFee {
    uint256 nativeFee;
    uint256 lzTokenFee;
}

/// @notice LayerZero V2 messaging dispatch receipt.
/// @param guid Unique LayerZero global message identifier.
/// @param nonce Sequence nonce assigned by LayerZero endpoint.
/// @param fee Payment fee breakdown struct.
struct MessagingReceipt {
    bytes32 guid;
    uint64 nonce;
    MessagingFee fee;
}

/// @notice LayerZero V2 origin metadata structure.
/// @param srcEid Source endpoint ID.
/// @param sender Remote sender address formatted as bytes32.
/// @param nonce Sequence nonce from source chain endpoint.
struct Origin {
    uint32 srcEid;
    bytes32 sender;
    uint64 nonce;
}

/// @title ILayerZeroEndpointV2
/// @notice Minimal vendor interface for LayerZero V2 endpoint interaction.
interface ILayerZeroEndpointV2 {
    /// @notice Sends a cross-chain message through LayerZero V2 endpoint.
    /// @param params Outbound messaging parameters.
    /// @param refundAddress Address receiving excess native gas refund.
    /// @return MessagingReceipt Receipt containing GUID, nonce, and fee.
    function send(MessagingParams calldata params, address refundAddress)
        external
        payable
        returns (MessagingReceipt memory);

    /// @notice Quotes the fee required to send a message through LayerZero V2.
    /// @param params Outbound messaging parameters.
    /// @param sender Address initiating the message send.
    /// @return MessagingFee Fee details containing native and ZRO token fee requirements.
    function quote(MessagingParams calldata params, address sender) external view returns (MessagingFee memory);
}

/// @title LayerZeroAdapter
/// @notice Bridgerton cross-chain message adapter for LayerZero V2 transport protocol.
/// @dev Maps canonical EVM chain IDs to LayerZero endpoint IDs (EIDs) and delegates message delivery.
contract LayerZeroAdapter is BaseAdapter {
    /// @notice Immutable reference to the local LayerZero V2 endpoint contract.
    ILayerZeroEndpointV2 public immutable endpoint;

    /// @notice Bidirectional mapping from EVM chain ID to LayerZero Endpoint ID (EID).
    mapping(uint64 => uint32) public chainToEid;

    /// @notice Bidirectional mapping from LayerZero Endpoint ID (EID) to EVM chain ID.
    mapping(uint32 => uint64) public eidToChain;

    /// @notice Default execution options byte payload (type-3 options, lzReceive gas 500,000).
    /// @dev Option format: uint16 type=3 (0x0003), uint8 worker id 1 (0x01), uint16 option size 17 (0x0011),
    /// uint8 option type 1 lzReceive (0x01), uint128 gas 500,000 (0x0000000000000000000000000007a120).
    bytes public executorOptions = hex"0003010011010000000000000000000000000007a120";

    /// @notice Thrown when an EVM chain ID or LayerZero EID lane is not configured.
    /// @param chainId EVM chain ID or cast EID that lacks lane configuration.
    error LaneNotConfigured(uint64 chainId);

    /// @notice Thrown when lzReceive is invoked by an unauthorized caller other than the endpoint.
    error NotEndpoint();

    /// @notice Emitted when a bidirectional chain ID to EID lane mapping is configured.
    /// @param chainId Canonical EVM chain ID.
    /// @param eid LayerZero Endpoint ID.
    event LaneSet(uint64 indexed chainId, uint32 indexed eid);

    /// @notice Emitted when custom execution options are updated.
    /// @param options New execution options byte payload.
    event ExecutorOptionsSet(bytes options);

    /// @notice Emitted when a message is dispatched via LayerZero for observability and message correlation.
    /// @param encodedMessageHash Keccak256 hash of the encoded message for vendor-agnostic correlation.
    /// @param guid LayerZero global unique identifier returned by the endpoint.
    /// @param nonce LayerZero sequence nonce assigned by the endpoint.
    event LayerZeroDispatched(bytes32 indexed encodedMessageHash, bytes32 guid, uint64 nonce);

    /// @notice Constructs the LayerZeroAdapter contract.
    /// @param router_ Address of the local Bridgerton Router contract.
    /// @param endpoint_ Address of the local LayerZero V2 Endpoint contract.
    /// @param owner_ Address designated as initial contract owner.
    constructor(address router_, address endpoint_, address owner_) BaseAdapter(router_, owner_) {
        endpoint = ILayerZeroEndpointV2(endpoint_);
    }

    /// @notice Configures the bidirectional mapping between an EVM chain ID and a LayerZero EID.
    /// @dev Only callable by contract owner. Emits LaneSet event.
    /// @param chainId Canonical EVM chain ID.
    /// @param eid LayerZero Endpoint ID.
    function setLane(uint64 chainId, uint32 eid) external onlyOwner {
        chainToEid[chainId] = eid;
        eidToChain[eid] = chainId;
        emit LaneSet(chainId, eid);
    }

    /// @notice Configures custom execution options for LayerZero message delivery.
    /// @dev Only callable by contract owner. Emits ExecutorOptionsSet event.
    /// @param options Execution options byte payload.
    function setExecutorOptions(bytes calldata options) external onlyOwner {
        executorOptions = options;
        emit ExecutorOptionsSet(options);
    }

    /// @notice Estimates native gas fee required to transport a message via LayerZero V2.
    /// @param dstChainId Target destination EVM chain ID.
    /// @param encodedMessage ABI-encoded MessageLib.Message payload.
    /// @return Estimated native gas token fee.
    function estimateFee(uint64 dstChainId, bytes calldata encodedMessage) external view override returns (uint256) {
        uint32 eid = chainToEid[dstChainId];
        if (eid == 0) revert LaneNotConfigured(dstChainId);

        MessagingFee memory fee = endpoint.quote(
            MessagingParams({
                dstEid: eid,
                receiver: remoteAdapters[dstChainId],
                message: encodedMessage,
                options: executorOptions,
                payInLzToken: false
            }),
            address(this)
        );
        return fee.nativeFee;
    }

    /// @notice Inbound callback invoked by LayerZero V2 endpoint to deliver messages.
    /// @param origin LayerZero message origin metadata including source EID and remote sender.
    /// @param message ABI-encoded MessageLib.Message payload.
    function lzReceive(
        Origin calldata origin,
        bytes32,
        /*guid*/
        bytes calldata message,
        address,
        /*executor*/
        bytes calldata /*extraData*/
    )
        external
    {
        if (msg.sender != address(endpoint)) revert NotEndpoint();

        uint64 srcChainId = eidToChain[origin.srcEid];
        if (srcChainId == 0) revert LaneNotConfigured(uint64(origin.srcEid));

        _checkRemote(srcChainId, origin.sender);
        _deliverToRouter(srcChainId, message);
    }

    /// @dev Protocol-specific outbound transport implementation for LayerZero V2.
    /// @param dstChainId Target destination EVM chain ID.
    /// @param encodedMessage ABI-encoded MessageLib.Message payload.
    function _transport(uint64 dstChainId, bytes calldata encodedMessage) internal override {
        uint32 eid = chainToEid[dstChainId];
        if (eid == 0) revert LaneNotConfigured(dstChainId);

        MessagingReceipt memory receipt = endpoint.send{value: msg.value}(
            MessagingParams({
                dstEid: eid,
                receiver: remoteAdapters[dstChainId],
                message: encodedMessage,
                options: executorOptions,
                payInLzToken: false
            }),
            msg.sender
        );
        emit LayerZeroDispatched(keccak256(encodedMessage), receipt.guid, receipt.nonce);
    }
}
