// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {
    ILayerZeroEndpointV2,
    MessagingParams,
    MessagingFee,
    MessagingReceipt
} from "../../src/adapters/LayerZeroAdapter.sol";

/// @title MockLZEndpoint
/// @notice Mock LayerZero V2 Endpoint contract for testing LayerZeroAdapter.
contract MockLZEndpoint is ILayerZeroEndpointV2 {
    uint32 public lastDstEid;
    bytes32 public lastReceiver;
    bytes public lastMessage;
    uint256 public lastValue;
    address public lastRefund;
    uint64 private nonceCounter;

    /// @notice Records outbound params and returns receipt with deterministic guid and nonce.
    function send(MessagingParams calldata params, address refundAddress)
        external
        payable
        override
        returns (MessagingReceipt memory)
    {
        lastDstEid = params.dstEid;
        lastReceiver = params.receiver;
        lastMessage = params.message;
        lastValue = msg.value;
        lastRefund = refundAddress;

        nonceCounter++;
        return MessagingReceipt({
            guid: keccak256(abi.encode(params.message, nonceCounter)),
            nonce: nonceCounter,
            fee: MessagingFee(0, 0)
        });
    }

    /// @notice Returns mock fee quote of 0.003 ether native fee.
    function quote(MessagingParams calldata, address) external pure override returns (MessagingFee memory) {
        return MessagingFee({nativeFee: 0.003 ether, lzTokenFee: 0});
    }
}
