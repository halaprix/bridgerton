// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {Test} from "forge-std/Test.sol";
import {WormholeAdapter, IWormholeRelayer} from "../../src/adapters/WormholeAdapter.sol";
import {BaseAdapter} from "../../src/adapters/BaseAdapter.sol";
import {Router} from "../../src/Router.sol";
import {MockWormholeRelayer} from "../mocks/MockWormholeRelayer.sol";
import {MockReceiver} from "../mocks/MockReceiver.sol";
import {MessageLib, MessageStatus} from "../../src/libraries/MessageLib.sol";
import {Ownable} from "solady/auth/Ownable.sol";

event WormholeDispatched(bytes32 indexed encodedMessageHash, uint64 sequence);

contract WormholeAdapterTest is Test {
    Router public router;
    WormholeAdapter public adapter;
    MockWormholeRelayer public relayer;
    MockReceiver public receiver;

    uint64 public constant LOCAL_CHAIN_ID = 1;
    uint64 public constant DST_CHAIN_ID = 2;
    uint16 public constant WH_CHAIN_ID = 30;

    address public owner = address(0x10);
    address public keeper = address(0x20);
    address public remoteAddr = address(0x1234);
    bytes32 public remoteBytes = bytes32(uint256(uint160(remoteAddr)));

    function setUp() public {
        router = new Router(LOCAL_CHAIN_ID, owner, keeper);
        relayer = new MockWormholeRelayer();
        adapter = new WormholeAdapter(address(router), address(relayer), owner);
        receiver = new MockReceiver();

        vm.startPrank(owner);
        router.setAdapter(address(adapter), true);
        adapter.setLane(DST_CHAIN_ID, WH_CHAIN_ID);
        adapter.setRemote(DST_CHAIN_ID, remoteBytes);
        vm.stopPrank();
    }

    function test_SetLane() public {
        vm.prank(owner);
        adapter.setLane(5, 50);
        assertEq(adapter.chainToWormhole(5), 50);
        assertEq(adapter.wormholeToChain(50), 5);
    }

    function test_RevertWhen_OnlyOwnerSetsLane() public {
        vm.prank(address(0xdead));
        vm.expectRevert(Ownable.Unauthorized.selector);
        adapter.setLane(5, 50);
    }

    function test_SendTransportsViaRelayer() public {
        bytes memory payload = abi.encode("test payload");
        MessageLib.Message memory m = MessageLib.Message({
            srcChainId: LOCAL_CHAIN_ID,
            dstChainId: DST_CHAIN_ID,
            sender: address(this),
            receiver: address(receiver),
            nonce: 1,
            quorum: 1,
            payload: payload
        });
        bytes memory encoded = MessageLib.encode(m);
        uint256 sendValue = 0.05 ether;
        vm.deal(address(router), sendValue);

        vm.prank(address(router));
        adapter.sendMessage{value: sendValue}(DST_CHAIN_ID, encoded);

        assertEq(relayer.lastTargetChain(), WH_CHAIN_ID);
        assertEq(relayer.lastTargetAddress(), remoteAddr);
        assertEq(keccak256(relayer.lastPayload()), keccak256(encoded));
        assertEq(relayer.lastGasLimit(), 300_000);
        assertEq(relayer.lastValue(), sendValue);
    }

    function test_EstimateFeeDelegatesToRelayer() public view {
        bytes memory encoded = abi.encode("test payload");
        uint256 fee = adapter.estimateFee(DST_CHAIN_ID, encoded);
        assertEq(fee, 0.002 ether);
    }

    function test_RevertWhen_NoLane() public {
        uint64 unconfiguredChain = 99;
        vm.prank(owner);
        adapter.setRemote(unconfiguredChain, remoteBytes);

        bytes memory encoded = abi.encode("test payload");
        vm.prank(address(router));
        vm.expectRevert(abi.encodeWithSelector(WormholeAdapter.LaneNotConfigured.selector, unconfiguredChain));
        adapter.sendMessage(unconfiguredChain, encoded);
    }

    function test_InboundDeliversToRouter() public {
        MessageLib.Message memory m = MessageLib.Message({
            srcChainId: DST_CHAIN_ID,
            dstChainId: LOCAL_CHAIN_ID,
            sender: address(0x1),
            receiver: address(receiver),
            nonce: 1,
            quorum: 1,
            payload: abi.encode("inbound message")
        });
        bytes memory encoded = MessageLib.encode(m);
        bytes32 id = MessageLib.id(m);

        vm.prank(address(relayer));
        adapter.receiveWormholeMessages(encoded, new bytes[](0), remoteBytes, WH_CHAIN_ID, bytes32(0));

        assertEq(uint8(router.statusOf(id)), uint8(MessageStatus.Delivered));
    }

    function test_RevertWhen_PayloadSourceChainMismatchesVerifiedLane() public {
        uint64 claimedSrcChainId = 777;
        MessageLib.Message memory m = MessageLib.Message({
            srcChainId: claimedSrcChainId,
            dstChainId: LOCAL_CHAIN_ID,
            sender: address(0x1),
            receiver: address(receiver),
            nonce: 1,
            quorum: 1,
            payload: abi.encode("spoofed source chain")
        });
        bytes memory encoded = MessageLib.encode(m);
        bytes32 id = MessageLib.id(m);

        // Wormhole chain id -> sender verifies as the configured DST_CHAIN_ID lane, but the
        // payload itself claims a different srcChainId.
        vm.prank(address(relayer));
        vm.expectRevert(
            abi.encodeWithSelector(BaseAdapter.SourceChainMismatch.selector, claimedSrcChainId, DST_CHAIN_ID)
        );
        adapter.receiveWormholeMessages(encoded, new bytes[](0), remoteBytes, WH_CHAIN_ID, bytes32(0));

        assertEq(uint8(router.statusOf(id)), uint8(MessageStatus.None), "message should not be delivered");
    }

    function test_RevertWhen_InboundNotEndpoint() public {
        MessageLib.Message memory m = MessageLib.Message({
            srcChainId: DST_CHAIN_ID,
            dstChainId: LOCAL_CHAIN_ID,
            sender: address(0x1),
            receiver: address(receiver),
            nonce: 1,
            quorum: 1,
            payload: abi.encode("inbound message")
        });
        bytes memory encoded = MessageLib.encode(m);

        vm.prank(address(0xdead));
        vm.expectRevert(WormholeAdapter.NotEndpoint.selector);
        adapter.receiveWormholeMessages(encoded, new bytes[](0), remoteBytes, WH_CHAIN_ID, bytes32(0));
    }

    function test_RevertWhen_InboundUntrustedRemote() public {
        MessageLib.Message memory m = MessageLib.Message({
            srcChainId: DST_CHAIN_ID,
            dstChainId: LOCAL_CHAIN_ID,
            sender: address(0x1),
            receiver: address(receiver),
            nonce: 1,
            quorum: 1,
            payload: abi.encode("inbound message")
        });
        bytes memory encoded = MessageLib.encode(m);
        bytes32 untrustedRemote = bytes32(uint256(uint160(address(0xbad))));

        vm.prank(address(relayer));
        vm.expectRevert(BaseAdapter.UntrustedRemote.selector);
        adapter.receiveWormholeMessages(encoded, new bytes[](0), untrustedRemote, WH_CHAIN_ID, bytes32(0));
    }

    function test_RevertWhen_InboundUnknownWormholeChain() public {
        MessageLib.Message memory m = MessageLib.Message({
            srcChainId: DST_CHAIN_ID,
            dstChainId: LOCAL_CHAIN_ID,
            sender: address(0x1),
            receiver: address(receiver),
            nonce: 1,
            quorum: 1,
            payload: abi.encode("inbound message")
        });
        bytes memory encoded = MessageLib.encode(m);
        uint16 unknownWhChain = 999;

        vm.prank(address(relayer));
        vm.expectRevert(abi.encodeWithSelector(WormholeAdapter.LaneNotConfigured.selector, uint64(unknownWhChain)));
        adapter.receiveWormholeMessages(encoded, new bytes[](0), remoteBytes, unknownWhChain, bytes32(0));
    }

    function test_WormholeDispatchedEventEmittedOnSend() public {
        MessageLib.Message memory m = MessageLib.Message({
            srcChainId: LOCAL_CHAIN_ID,
            dstChainId: DST_CHAIN_ID,
            sender: address(this),
            receiver: address(receiver),
            nonce: 1,
            quorum: 1,
            payload: abi.encode("wormhole test")
        });
        bytes memory encoded = MessageLib.encode(m);
        uint256 sendValue = 0.05 ether;

        vm.deal(address(router), sendValue);
        vm.prank(address(router));

        bytes32 expectedHash = keccak256(encoded);
        uint64 expectedSequence = 1;

        vm.expectEmit(true, false, false, false);
        emit WormholeDispatched(expectedHash, expectedSequence);

        adapter.sendMessage{value: sendValue}(DST_CHAIN_ID, encoded);
    }
}
