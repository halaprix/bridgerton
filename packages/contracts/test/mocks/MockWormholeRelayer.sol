// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {IWormholeRelayer} from "../../src/adapters/WormholeAdapter.sol";

/// @title MockWormholeRelayer
/// @notice Mock implementation of Wormhole automatic relayer for adapter testing.
contract MockWormholeRelayer is IWormholeRelayer {
    uint16 public lastTargetChain;
    address public lastTargetAddress;
    bytes public lastPayload;
    uint256 public lastReceiverValue;
    uint256 public lastGasLimit;
    uint256 public lastValue;

    function sendPayloadToEvm(
        uint16 targetChain,
        address targetAddress,
        bytes memory payload,
        uint256 receiverValue,
        uint256 gasLimit
    ) external payable override returns (uint64 sequence) {
        lastTargetChain = targetChain;
        lastTargetAddress = targetAddress;
        lastPayload = payload;
        lastReceiverValue = receiverValue;
        lastGasLimit = gasLimit;
        lastValue = msg.value;
        return 1;
    }

    function quoteEVMDeliveryPrice(uint16, uint256, uint256)
        external
        pure
        override
        returns (uint256 nativePriceQuote, uint256 targetChainRefundPerGasUnused)
    {
        return (0.002 ether, 0);
    }
}
