// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {BaseAdapter} from "../../src/adapters/BaseAdapter.sol";

/// @title LocalRelayAdapter
/// @notice Lightweight adapter for local e2e testing that emits Relay events on transport.
contract LocalRelayAdapter is BaseAdapter {
    /// @notice Authorized relayer address allowed to deliver inbound messages.
    address public relayer;

    /// @notice Thrown when caller of relayIn is not the authorized relayer.
    error NotRelayer();

    /// @notice Emitted when a message is dispatched to a destination chain.
    event Relay(uint64 dstChainId, bytes encodedMessage);

    /// @notice Emitted when the relayer address is updated.
    event RelayerSet(address indexed relayer);

    constructor(address router_, address owner_) BaseAdapter(router_, owner_) {}

    /// @notice Sets the authorized relayer address.
    function setRelayer(address relayer_) external onlyOwner {
        relayer = relayer_;
        emit RelayerSet(relayer_);
    }

    /// @notice Fee estimation returns 0 for local relay.
    function estimateFee(uint64, bytes calldata) external pure override returns (uint256) {
        return 0;
    }

    /// @dev Outbound transport logic: emits Relay event.
    function _transport(uint64 dstChainId, bytes calldata encodedMessage) internal override {
        emit Relay(dstChainId, encodedMessage);
    }

    /// @notice Delivers an incoming cross-chain message to the local Router.
    /// @param srcChainId Source chain domain identifier attested by the trusted off-chain relayer.
    function relayIn(uint64 srcChainId, bytes calldata encodedMessage) external {
        if (msg.sender != relayer) revert NotRelayer();
        _deliverToRouter(srcChainId, encodedMessage);
    }
}
