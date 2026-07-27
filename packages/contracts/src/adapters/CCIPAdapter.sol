// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {BaseAdapter} from "./BaseAdapter.sol";

/// @notice CCIP EVM token amount representation for cross-chain token transfers.
/// @param token Address of token being transferred.
/// @param amount Amount of token being transferred.
struct EVMTokenAmount {
    address token;
    uint256 amount;
}

/// @notice CCIP EVM outbound message payload structure.
/// @param receiver Encoded destination receiver address.
/// @param data Encoded cross-chain message payload.
/// @param tokenAmounts Array of token amounts to bridge.
/// @param feeToken Address of token used to pay CCIP fees (address(0) for native token).
/// @param extraArgs Additional protocol-specific execution parameters.
struct EVM2AnyMessage {
    bytes receiver;
    bytes data;
    EVMTokenAmount[] tokenAmounts;
    address feeToken;
    bytes extraArgs;
}

/// @notice CCIP inbound message payload structure.
/// @param messageId Unique identifier assigned by CCIP router.
/// @param sourceChainSelector CCIP selector of source network.
/// @param sender Encoded sender address on source chain.
/// @param data Encoded cross-chain message payload.
/// @param destTokenAmounts Array of token amounts received.
struct Any2EVMMessage {
    bytes32 messageId;
    uint64 sourceChainSelector;
    bytes sender;
    bytes data;
    EVMTokenAmount[] destTokenAmounts;
}

/// @title ICCIPRouterClient
/// @notice Minimal Chainlink CCIP Router interface required for message transport and fee estimation.
interface ICCIPRouterClient {
    /// @notice Sends a cross-chain message via CCIP.
    /// @param destinationChainSelector CCIP selector of destination network.
    /// @param message Cross-chain message struct.
    /// @return Unique CCIP message identifier.
    function ccipSend(uint64 destinationChainSelector, EVM2AnyMessage calldata message)
        external
        payable
        returns (bytes32);

    /// @notice Estimates fee required to deliver a CCIP message.
    /// @param destinationChainSelector CCIP selector of destination network.
    /// @param message Cross-chain message struct.
    /// @return Fee amount denominated in native token or specified feeToken.
    function getFee(uint64 destinationChainSelector, EVM2AnyMessage calldata message) external view returns (uint256);
}

/// @title CCIPAdapter
/// @notice Chainlink CCIP cross-chain message transport adapter for Bridgerton.
/// @dev Extends BaseAdapter to map canonical EVM chain IDs to CCIP chain selectors and route messages via CCIP Router.
contract CCIPAdapter is BaseAdapter {
    /// @notice Immutable Chainlink CCIP Router contract client.
    ICCIPRouterClient public immutable ccipRouter;

    /// @notice Mapping from canonical EVM chain ID to CCIP destination chain selector.
    mapping(uint64 => uint64) public chainToSelector;

    /// @notice Mapping from CCIP source chain selector to canonical EVM chain ID.
    mapping(uint64 => uint64) public selectorToChain;

    /// @notice Thrown when caller is not the authorized CCIP Router endpoint.
    error NotEndpoint();

    /// @notice Thrown when no CCIP lane selector mapping exists for a given chain ID or selector.
    /// @param id Unmapped chain ID or CCIP selector.
    error LaneNotConfigured(uint64 id);

    /// @notice Emitted when a CCIP lane mapping is configured.
    /// @param chainId Canonical EVM chain domain identifier.
    /// @param selector CCIP chain selector.
    event LaneSet(uint64 indexed chainId, uint64 indexed selector);

    /// @notice Emitted when a message is dispatched via CCIP for observability and message correlation.
    /// @param encodedMessageHash Keccak256 hash of the encoded message for vendor-agnostic correlation.
    /// @param ccipMessageId CCIP message identifier returned by the CCIP router.
    event CCIPDispatched(bytes32 indexed encodedMessageHash, bytes32 indexed ccipMessageId);

    /// @notice Constructs the CCIPAdapter contract.
    /// @param router_ Address of local Bridgerton Router.
    /// @param ccipRouter_ Address of Chainlink CCIP Router.
    /// @param owner_ Address designated as initial contract owner.
    constructor(address router_, address ccipRouter_, address owner_) BaseAdapter(router_, owner_) {
        ccipRouter = ICCIPRouterClient(ccipRouter_);
    }

    /// @notice Configures bidirectional mapping between canonical EVM chain ID and CCIP chain selector.
    /// @dev Callable only by contract owner. Emits LaneSet event.
    /// @param chainId Canonical EVM chain ID.
    /// @param selector CCIP network domain selector.
    function setLane(uint64 chainId, uint64 selector) external onlyOwner {
        chainToSelector[chainId] = selector;
        selectorToChain[selector] = chainId;
        emit LaneSet(chainId, selector);
    }

    /// @notice Estimates fee in native token required to send message to target chain via CCIP.
    /// @param dstChainId Target destination chain ID.
    /// @param encodedMessage ABI-encoded MessageLib.Message payload.
    /// @return Estimated fee in native gas token.
    function estimateFee(uint64 dstChainId, bytes calldata encodedMessage) external view override returns (uint256) {
        uint64 selector = chainToSelector[dstChainId];
        if (selector == 0) revert LaneNotConfigured(dstChainId);

        EVM2AnyMessage memory message = EVM2AnyMessage({
            receiver: abi.encode(address(uint160(uint256(remoteAdapters[dstChainId])))),
            data: encodedMessage,
            tokenAmounts: new EVMTokenAmount[](0),
            feeToken: address(0),
            extraArgs: ""
        });

        return ccipRouter.getFee(selector, message);
    }

    /// @notice Inbound callback executed by CCIP Router upon cross-chain message delivery.
    /// @dev Validates endpoint authorization, selector mapping, and remote adapter origin before router delivery.
    /// @param message Inbound CCIP message struct containing source selector, sender, and payload.
    function ccipReceive(Any2EVMMessage calldata message) external {
        if (msg.sender != address(ccipRouter)) revert NotEndpoint();

        uint64 srcChainId = selectorToChain[message.sourceChainSelector];
        if (srcChainId == 0) revert LaneNotConfigured(message.sourceChainSelector);

        address senderAddr = abi.decode(message.sender, (address));
        bytes32 claimed = bytes32(uint256(uint160(senderAddr)));
        _checkRemote(srcChainId, claimed);
        _deliverToRouter(srcChainId, message.data);
    }

    /// @dev Subclass implementation of outbound transport via CCIP Router.
    /// @param dstChainId Target destination chain ID.
    /// @param encodedMessage ABI-encoded MessageLib.Message payload.
    function _transport(uint64 dstChainId, bytes calldata encodedMessage) internal override {
        uint64 selector = chainToSelector[dstChainId];
        if (selector == 0) revert LaneNotConfigured(dstChainId);

        EVM2AnyMessage memory message = EVM2AnyMessage({
            receiver: abi.encode(address(uint160(uint256(remoteAdapters[dstChainId])))),
            data: encodedMessage,
            tokenAmounts: new EVMTokenAmount[](0),
            feeToken: address(0),
            extraArgs: ""
        });

        bytes32 ccipMessageId = ccipRouter.ccipSend{value: msg.value}(selector, message);
        emit CCIPDispatched(keccak256(encodedMessage), ccipMessageId);
    }
}
