// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {Test} from "forge-std/Test.sol";
import {MessageLib, MessageStatus} from "../src/libraries/MessageLib.sol";

contract MessageLibTest is Test {
    function test_IdIsDeterministic() public pure {
        MessageLib.Message memory msg1 = MessageLib.Message({
            srcChainId: 1,
            dstChainId: 10,
            sender: address(0x1111),
            receiver: address(0x2222),
            nonce: 42,
            quorum: 1,
            payload: abi.encode("Hello Bridgerton")
        });

        MessageLib.Message memory msg2 = MessageLib.Message({
            srcChainId: 1,
            dstChainId: 10,
            sender: address(0x1111),
            receiver: address(0x2222),
            nonce: 42,
            quorum: 1,
            payload: abi.encode("Hello Bridgerton")
        });

        bytes32 id1 = MessageLib.id(msg1);
        bytes32 id2 = MessageLib.id(msg2);

        assertEq(id1, id2, "ID should be deterministic for identical messages");
    }

    function test_IdChangesWithNonce() public pure {
        MessageLib.Message memory msg1 = MessageLib.Message({
            srcChainId: 1,
            dstChainId: 10,
            sender: address(0x1111),
            receiver: address(0x2222),
            nonce: 1,
            quorum: 1,
            payload: abi.encode("Hello Bridgerton")
        });

        MessageLib.Message memory msg2 = MessageLib.Message({
            srcChainId: 1,
            dstChainId: 10,
            sender: address(0x1111),
            receiver: address(0x2222),
            nonce: 2,
            quorum: 1,
            payload: abi.encode("Hello Bridgerton")
        });

        bytes32 id1 = MessageLib.id(msg1);
        bytes32 id2 = MessageLib.id(msg2);

        assertTrue(id1 != id2, "ID should change when nonce changes");
    }

    function test_IdChangesWithQuorum() public pure {
        MessageLib.Message memory msg1 = MessageLib.Message({
            srcChainId: 1,
            dstChainId: 10,
            sender: address(0x1111),
            receiver: address(0x2222),
            nonce: 1,
            quorum: 1,
            payload: abi.encode("Hello Bridgerton")
        });

        MessageLib.Message memory msg2 = MessageLib.Message({
            srcChainId: 1,
            dstChainId: 10,
            sender: address(0x1111),
            receiver: address(0x2222),
            nonce: 1,
            quorum: 2,
            payload: abi.encode("Hello Bridgerton")
        });

        assertTrue(MessageLib.id(msg1) != MessageLib.id(msg2), "ID should change when quorum changes");
    }

    function test_EncodeDecodeRoundTrip() public pure {
        MessageLib.Message memory originalMsg = MessageLib.Message({
            srcChainId: 100,
            dstChainId: 200,
            sender: address(0xABCD),
            receiver: address(0xDCBA),
            nonce: 999,
            quorum: 1,
            payload: hex"deadbeef"
        });

        bytes memory encoded = MessageLib.encode(originalMsg);
        MessageLib.Message memory decodedMsg = MessageLib.decode(encoded);

        assertEq(decodedMsg.srcChainId, originalMsg.srcChainId, "srcChainId mismatch");
        assertEq(decodedMsg.dstChainId, originalMsg.dstChainId, "dstChainId mismatch");
        assertEq(decodedMsg.sender, originalMsg.sender, "sender mismatch");
        assertEq(decodedMsg.receiver, originalMsg.receiver, "receiver mismatch");
        assertEq(decodedMsg.nonce, originalMsg.nonce, "nonce mismatch");
        assertEq(decodedMsg.payload, originalMsg.payload, "payload mismatch");
    }

    function test_ReceiptDigest() public pure {
        MessageLib.Receipt memory receipt = MessageLib.Receipt({
            messageId: keccak256("messageId"), dstChainId: 42, success: true, returnDataHash: keccak256("returnData")
        });

        bytes32 digest = MessageLib.receiptDigest(receipt);
        bytes32 expectedDigest =
            keccak256(abi.encode(receipt.messageId, receipt.dstChainId, receipt.success, receipt.returnDataHash));

        assertEq(digest, expectedDigest, "Receipt digest mismatch");
    }
}
