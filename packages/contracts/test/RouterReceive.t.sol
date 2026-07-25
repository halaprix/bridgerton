// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {Test} from "forge-std/Test.sol";
import {Router} from "../src/Router.sol";
import {MockReceiver} from "./mocks/MockReceiver.sol";
import {MockAdapter} from "./mocks/MockAdapter.sol";
import {MessageLib, MessageStatus} from "../src/libraries/MessageLib.sol";
import {ECDSA} from "solady/utils/ECDSA.sol";

contract RouterReceiveTest is Test {
    Router public router;
    MockReceiver public receiver;
    MockAdapter public adapter;

    uint64 public constant LOCAL_CHAIN_ID = 1;
    uint64 public constant SRC_CHAIN_ID = 10;
    uint64 public constant DST_CHAIN_ID = 20;

    uint256 public constant KEEPER_PK = 0xA11CE;
    address public keeper;
    address public owner = address(0x10);

    event MessageReceived(bytes32 indexed messageId, uint64 indexed srcChainId, address indexed receiver);
    event MessageExecuted(bytes32 indexed messageId, uint64 indexed srcChainId, bool success, bytes32 returnDataHash);
    event MessageAcknowledged(bytes32 indexed messageId, bool success);

    function _sigs(bytes memory sig) internal pure returns (bytes[] memory arr) {
        arr = new bytes[](1);
        arr[0] = sig;
    }

    function setUp() public {
        keeper = vm.addr(KEEPER_PK);
        vm.prank(owner);
        router = new Router(LOCAL_CHAIN_ID, owner, keeper);
        receiver = new MockReceiver();
        adapter = new MockAdapter();
        vm.prank(owner);
        router.setAdapter(address(adapter), true);
    }

    function _createSampleMessage() internal view returns (MessageLib.Message memory) {
        return MessageLib.Message({
            srcChainId: SRC_CHAIN_ID,
            dstChainId: LOCAL_CHAIN_ID,
            sender: address(0x123),
            receiver: address(receiver),
            nonce: 1,
            quorum: 1,
            payload: abi.encode("test payload")
        });
    }

    function test_DeliverExecutesReceiverAndStoresReceipt() public {
        MessageLib.Message memory m = _createSampleMessage();
        bytes32 messageId = MessageLib.id(m);

        vm.prank(address(adapter));
        router.deliver(m);

        assertEq(receiver.lastMessageId(), messageId, "Message ID mismatch in receiver");
        assertEq(receiver.lastSrcChainId(), SRC_CHAIN_ID, "srcChainId mismatch in receiver");
        assertEq(receiver.lastSender(), address(0x123), "Sender mismatch in receiver");
        assertEq(receiver.lastPayload(), abi.encode("test payload"), "Payload mismatch in receiver");

        assertEq(uint8(router.statusOf(messageId)), uint8(MessageStatus.Delivered), "Status should be Delivered");

        MessageLib.Receipt memory r = router.receiptOf(messageId);
        assertEq(r.messageId, messageId, "Receipt messageId mismatch");
        assertEq(r.dstChainId, LOCAL_CHAIN_ID, "Receipt dstChainId mismatch");
        assertTrue(r.success, "Receipt success should be true");
        assertEq(r.returnDataHash, keccak256(abi.encode("ok")), "Receipt returnDataHash mismatch");
    }

    function test_DeliverEmitsReceivedAndExecuted() public {
        MessageLib.Message memory m = _createSampleMessage();
        bytes32 messageId = MessageLib.id(m);

        vm.expectEmit(true, true, true, true);
        emit MessageReceived(messageId, SRC_CHAIN_ID, address(receiver));

        vm.expectEmit(true, true, true, true);
        emit MessageExecuted(messageId, SRC_CHAIN_ID, true, keccak256(abi.encode("ok")));

        vm.prank(address(adapter));
        router.deliver(m);
    }

    function test_RevertWhen_DeliverFromNonAdapter() public {
        MessageLib.Message memory m = _createSampleMessage();

        vm.prank(address(0x999));
        vm.expectRevert(Router.AdapterNotAllowed.selector);
        router.deliver(m);
    }

    function test_RevertWhen_DeliverWrongChain() public {
        MessageLib.Message memory m = MessageLib.Message({
            srcChainId: SRC_CHAIN_ID,
            dstChainId: DST_CHAIN_ID, // 20 != LOCAL_CHAIN_ID (1)
            sender: address(0x123),
            receiver: address(receiver),
            nonce: 1,
            quorum: 1,
            payload: abi.encode("wrong chain payload")
        });

        vm.prank(address(adapter));
        vm.expectRevert(Router.WrongDestinationChain.selector);
        router.deliver(m);
    }

    function test_DeliverIsIdempotent() public {
        MessageLib.Message memory m = _createSampleMessage();

        vm.prank(address(adapter));
        router.deliver(m);

        vm.prank(address(adapter));
        vm.expectRevert(Router.AlreadyDelivered.selector);
        router.deliver(m);
    }

    function test_DeliverReceiverRevert_StoresFailedReceipt() public {
        receiver.setShouldRevert(true);
        MessageLib.Message memory m = _createSampleMessage();
        bytes32 messageId = MessageLib.id(m);

        vm.expectEmit(true, true, true, true);
        emit MessageExecuted(messageId, SRC_CHAIN_ID, false, bytes32(0));

        vm.prank(address(adapter));
        router.deliver(m);

        assertEq(uint8(router.statusOf(messageId)), uint8(MessageStatus.Delivered), "Status should be Delivered");

        MessageLib.Receipt memory r = router.receiptOf(messageId);
        assertEq(r.messageId, messageId, "Receipt messageId mismatch");
        assertEq(r.dstChainId, LOCAL_CHAIN_ID, "Receipt dstChainId mismatch");
        assertFalse(r.success, "Receipt success should be false");
        assertEq(r.returnDataHash, bytes32(0), "Receipt returnDataHash should be zero bytes32");
    }

    function test_AcknowledgeWithValidSig_SetsAcknowledged() public {
        bytes memory payload = abi.encode("send payload");
        bytes32 messageId = router.sendMessage(DST_CHAIN_ID, address(receiver), payload, address(adapter));

        MessageLib.Receipt memory r = MessageLib.Receipt({
            messageId: messageId, dstChainId: DST_CHAIN_ID, success: true, returnDataHash: keccak256("retData")
        });

        bytes32 digest = MessageLib.receiptDigest(r);
        bytes32 ethSignedDigest = ECDSA.toEthSignedMessageHash(digest);
        (uint8 v, bytes32 rSig, bytes32 sSig) = vm.sign(KEEPER_PK, ethSignedDigest);
        bytes memory signature = abi.encodePacked(rSig, sSig, v);

        vm.expectEmit(true, true, true, true);
        emit MessageAcknowledged(messageId, true);

        router.acknowledge(r, _sigs(signature));

        assertEq(uint8(router.statusOf(messageId)), uint8(MessageStatus.Acknowledged), "Status should be Acknowledged");

        MessageLib.Receipt memory storedReceipt = router.receiptOf(messageId);
        assertEq(storedReceipt.messageId, messageId, "Receipt messageId mismatch");
        assertEq(storedReceipt.dstChainId, DST_CHAIN_ID, "Receipt dstChainId mismatch");
        assertTrue(storedReceipt.success, "Receipt success mismatch");
        assertEq(storedReceipt.returnDataHash, keccak256("retData"), "Receipt returnDataHash mismatch");
    }

    function test_RevertWhen_AckBadSigner() public {
        bytes memory payload = abi.encode("send payload");
        bytes32 messageId = router.sendMessage(DST_CHAIN_ID, address(receiver), payload, address(adapter));

        MessageLib.Receipt memory r = MessageLib.Receipt({
            messageId: messageId, dstChainId: DST_CHAIN_ID, success: true, returnDataHash: keccak256("retData")
        });

        bytes32 digest = MessageLib.receiptDigest(r);
        bytes32 ethSignedDigest = ECDSA.toEthSignedMessageHash(digest);

        uint256 BAD_PK = 0xBAD;
        (uint8 v, bytes32 rSig, bytes32 sSig) = vm.sign(BAD_PK, ethSignedDigest);
        bytes memory signature = abi.encodePacked(rSig, sSig, v);

        vm.expectRevert(Router.InvalidMultiSigKeeper.selector);
        router.acknowledge(r, _sigs(signature));
    }

    function test_RevertWhen_AckWrongStatus() public {
        MessageLib.Receipt memory r1 = MessageLib.Receipt({
            messageId: bytes32(uint256(12345)), dstChainId: DST_CHAIN_ID, success: true, returnDataHash: bytes32(0)
        });

        bytes32 digest1 = MessageLib.receiptDigest(r1);
        (uint8 v1, bytes32 rSig1, bytes32 sSig1) = vm.sign(KEEPER_PK, ECDSA.toEthSignedMessageHash(digest1));
        bytes memory sig1 = abi.encodePacked(rSig1, sSig1, v1);

        vm.expectRevert(Router.InvalidStatus.selector);
        router.acknowledge(r1, _sigs(sig1));

        bytes memory payload = abi.encode("send payload");
        bytes32 messageId = router.sendMessage(DST_CHAIN_ID, address(receiver), payload, address(adapter));

        MessageLib.Receipt memory r2 = MessageLib.Receipt({
            messageId: messageId, dstChainId: DST_CHAIN_ID, success: true, returnDataHash: keccak256("retData")
        });

        bytes32 digest2 = MessageLib.receiptDigest(r2);
        (uint8 v2, bytes32 rSig2, bytes32 sSig2) = vm.sign(KEEPER_PK, ECDSA.toEthSignedMessageHash(digest2));
        bytes memory sig2 = abi.encodePacked(rSig2, sSig2, v2);

        router.acknowledge(r2, _sigs(sig2));

        vm.expectRevert(Router.InvalidStatus.selector);
        router.acknowledge(r2, _sigs(sig2));
    }
}
