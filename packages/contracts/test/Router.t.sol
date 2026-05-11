// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import { Test } from "forge-std/Test.sol";
import { Router } from "../src/Router.sol";
import { MockAdapter } from "./mocks/MockAdapter.sol";
import { MessageLib, MessageStatus } from "../src/libraries/MessageLib.sol";
import { Ownable } from "solady/auth/Ownable.sol";

contract RouterTest is Test {
    Router public router;
    MockAdapter public adapter;

    uint64 public constant LOCAL_CHAIN_ID = 1;
    uint64 public constant DST_CHAIN_ID = 10;

    address public owner = address(0x10);
    address public keeper = address(0x20);
    address public receiver = address(0x30);

    event MessageSent(
        bytes32 indexed messageId,
        uint64 indexed dstChainId,
        address indexed sender,
        address receiver,
        address adapter,
        uint64 nonce
    );
    event AdapterSet(address indexed adapter, bool allowed);
    event KeeperSet(address indexed keeper);

    function setUp() public {
        vm.prank(owner);
        router = new Router(LOCAL_CHAIN_ID, owner, keeper);
        adapter = new MockAdapter();
        vm.prank(owner);
        router.setAdapter(address(adapter), true);
    }

    function test_SendEmitsMessageSentAndSetsStatus() public {
        bytes memory payload = abi.encode("test payload");
        uint64 expectedNonce = 1;

        MessageLib.Message memory m = MessageLib.Message({
            srcChainId: LOCAL_CHAIN_ID,
            dstChainId: DST_CHAIN_ID,
            sender: address(this),
            receiver: receiver,
            nonce: expectedNonce,
            payload: payload
        });
        bytes32 expectedId = MessageLib.id(m);

        vm.expectEmit(true, true, true, true);
        emit MessageSent(expectedId, DST_CHAIN_ID, address(this), receiver, address(adapter), expectedNonce);

        bytes32 messageId = router.sendMessage(DST_CHAIN_ID, receiver, payload, address(adapter));

        assertEq(messageId, expectedId, "Message ID mismatch");
        assertEq(uint8(router.statusOf(messageId)), uint8(MessageStatus.Sent), "Status should be Sent");
    }

    function test_SendIncrementsNonce_DistinctIds() public {
        bytes memory payload1 = abi.encode("msg1");
        bytes memory payload2 = abi.encode("msg2");

        bytes32 id1 = router.sendMessage(DST_CHAIN_ID, receiver, payload1, address(adapter));
        bytes32 id2 = router.sendMessage(DST_CHAIN_ID, receiver, payload2, address(adapter));

        assertTrue(id1 != id2, "Message IDs must be distinct");
        assertEq(router.nonce(), 2, "Nonce should be incremented to 2");
    }

    function test_RevertWhen_AdapterNotAllowed() public {
        address unallowedAdapter = address(0x999);
        bytes memory payload = abi.encode("test");

        vm.expectRevert(Router.AdapterNotAllowed.selector);
        router.sendMessage(DST_CHAIN_ID, receiver, payload, unallowedAdapter);
    }

    function test_SendForwardsEncodedMessageToAdapter() public {
        bytes memory payload = abi.encode("payload data");
        bytes32 messageId = router.sendMessage(DST_CHAIN_ID, receiver, payload, address(adapter));

        assertEq(adapter.callCount(), 1, "Adapter should have been called once");
        assertEq(adapter.lastDstChainId(), DST_CHAIN_ID, "Destination chain ID mismatch");

        bytes memory lastMsg = adapter.lastMessage();
        MessageLib.Message memory decoded = MessageLib.decode(lastMsg);

        assertEq(decoded.srcChainId, LOCAL_CHAIN_ID, "srcChainId mismatch");
        assertEq(decoded.dstChainId, DST_CHAIN_ID, "dstChainId mismatch");
        assertEq(decoded.sender, address(this), "sender mismatch");
        assertEq(decoded.receiver, receiver, "receiver mismatch");
        assertEq(decoded.nonce, 1, "nonce mismatch");
        assertEq(decoded.payload, payload, "payload mismatch");
        assertEq(MessageLib.id(decoded), messageId, "Decoded message ID mismatch");
    }

    function test_SendForwardsFee() public {
        bytes memory payload = abi.encode("payload");
        uint256 fee = 0.01 ether;

        vm.deal(address(this), fee);
        bytes32 messageId = router.sendMessage{value: fee}(DST_CHAIN_ID, receiver, payload, address(adapter));

        assertTrue(messageId != bytes32(0));
        assertEq(adapter.lastValue(), fee, "Adapter should receive forwarded fee");
    }

    function test_OnlyOwnerSetsAdapter() public {
        address nonOwner = address(0xdead);
        vm.prank(nonOwner);
        vm.expectRevert(Ownable.Unauthorized.selector);
        router.setAdapter(address(0x123), true);
    }
}
