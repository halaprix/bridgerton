// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {Test} from "forge-std/Test.sol";
import {LayerZeroAdapter, Origin, MessagingReceipt} from "../../src/adapters/LayerZeroAdapter.sol";
import {BaseAdapter} from "../../src/adapters/BaseAdapter.sol";
import {Router} from "../../src/Router.sol";
import {MockLZEndpoint} from "../mocks/MockLZEndpoint.sol";
import {MockReceiver} from "../mocks/MockReceiver.sol";
import {MessageLib, MessageStatus} from "../../src/libraries/MessageLib.sol";
import {Ownable} from "solady/auth/Ownable.sol";

contract LayerZeroAdapterTest is Test {
    Router public router;
    MockLZEndpoint public endpoint;
    LayerZeroAdapter public adapter;
    MockReceiver public receiver;

    uint64 public constant LOCAL_CHAIN_ID = 1;
    uint64 public constant REMOTE_CHAIN_ID = 2;
    uint32 public constant REMOTE_EID = 30184;

    address public owner = address(0x10);
    address public keeper = address(0x20);
    bytes32 public trustedRemote = bytes32(uint256(uint160(address(0x8888))));

    event LaneSet(uint64 indexed chainId, uint32 indexed eid);
    event LayerZeroDispatched(bytes32 indexed encodedMessageHash, bytes32 guid, uint64 nonce);

    function setUp() public {
        router = new Router(LOCAL_CHAIN_ID, owner, keeper);
        endpoint = new MockLZEndpoint();
        adapter = new LayerZeroAdapter(address(router), address(endpoint), owner);
        receiver = new MockReceiver();

        vm.startPrank(owner);
        router.setAdapter(address(adapter), true);
        adapter.setLane(REMOTE_CHAIN_ID, REMOTE_EID);
        adapter.setRemote(REMOTE_CHAIN_ID, trustedRemote);
        vm.stopPrank();
    }

    function test_SendTransportsViaEndpoint() public {
        bytes memory encodedMessage = abi.encode("test payload");
        uint256 sendValue = 0.05 ether;
        vm.deal(address(router), sendValue);

        vm.prank(address(router));
        adapter.sendMessage{value: sendValue}(REMOTE_CHAIN_ID, encodedMessage);

        assertEq(endpoint.lastDstEid(), REMOTE_EID, "dstEid mismatch");
        assertEq(endpoint.lastReceiver(), trustedRemote, "receiver mismatch");
        assertEq(keccak256(endpoint.lastMessage()), keccak256(encodedMessage), "message mismatch");
        assertEq(endpoint.lastValue(), sendValue, "value mismatch");
        assertEq(endpoint.lastRefund(), address(router), "refund address mismatch");
    }

    function test_EstimateFeeDelegatesToEndpoint() public view {
        bytes memory encodedMessage = abi.encode("estimate test");
        uint256 fee = adapter.estimateFee(REMOTE_CHAIN_ID, encodedMessage);
        assertEq(fee, 0.003 ether, "fee quote mismatch");
    }

    function test_RevertWhen_NoLane() public {
        uint64 unconfiguredChainId = 99;
        bytes memory encodedMessage = abi.encode("no lane");

        // Remote configured but lane not configured
        vm.prank(owner);
        adapter.setRemote(unconfiguredChainId, trustedRemote);

        vm.prank(address(router));
        vm.expectRevert(abi.encodeWithSelector(LayerZeroAdapter.LaneNotConfigured.selector, unconfiguredChainId));
        adapter.sendMessage(unconfiguredChainId, encodedMessage);

        vm.expectRevert(abi.encodeWithSelector(LayerZeroAdapter.LaneNotConfigured.selector, unconfiguredChainId));
        adapter.estimateFee(unconfiguredChainId, encodedMessage);
    }

    function test_InboundDeliversToRouter() public {
        MessageLib.Message memory m = MessageLib.Message({
            srcChainId: REMOTE_CHAIN_ID,
            dstChainId: LOCAL_CHAIN_ID,
            sender: address(0x1),
            receiver: address(receiver),
            nonce: 1,
            quorum: 1,
            payload: abi.encode("inbound test")
        });
        bytes memory encodedMessage = MessageLib.encode(m);
        bytes32 messageId = MessageLib.id(m);

        Origin memory origin = Origin({srcEid: REMOTE_EID, sender: trustedRemote, nonce: 1});

        vm.prank(address(endpoint));
        adapter.lzReceive(origin, bytes32(0), encodedMessage, address(0), "");

        assertEq(uint8(router.statusOf(messageId)), uint8(MessageStatus.Delivered), "status should be Delivered");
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
        bytes memory encodedMessage = MessageLib.encode(m);
        bytes32 messageId = MessageLib.id(m);

        // Origin metadata (srcEid -> sender) verifies as the configured REMOTE_CHAIN_ID lane,
        // but the payload itself claims a different srcChainId.
        Origin memory origin = Origin({srcEid: REMOTE_EID, sender: trustedRemote, nonce: 1});

        vm.prank(address(endpoint));
        vm.expectRevert(
            abi.encodeWithSelector(BaseAdapter.SourceChainMismatch.selector, claimedSrcChainId, REMOTE_CHAIN_ID)
        );
        adapter.lzReceive(origin, bytes32(0), encodedMessage, address(0), "");

        assertEq(uint8(router.statusOf(messageId)), uint8(MessageStatus.None), "message should not be delivered");
    }

    function test_RevertWhen_InboundNotEndpoint() public {
        Origin memory origin = Origin({srcEid: REMOTE_EID, sender: trustedRemote, nonce: 1});

        vm.prank(address(0xdead));
        vm.expectRevert(LayerZeroAdapter.NotEndpoint.selector);
        adapter.lzReceive(origin, bytes32(0), "payload", address(0), "");
    }

    function test_RevertWhen_InboundUntrustedRemote() public {
        Origin memory origin = Origin({srcEid: REMOTE_EID, sender: bytes32(uint256(0xbad)), nonce: 1});

        vm.prank(address(endpoint));
        vm.expectRevert(BaseAdapter.UntrustedRemote.selector);
        adapter.lzReceive(origin, bytes32(0), "payload", address(0), "");
    }

    function test_RevertWhen_InboundUnknownEid() public {
        uint32 unknownEid = 99999;
        Origin memory origin = Origin({srcEid: unknownEid, sender: trustedRemote, nonce: 1});

        vm.prank(address(endpoint));
        vm.expectRevert(abi.encodeWithSelector(LayerZeroAdapter.LaneNotConfigured.selector, uint64(unknownEid)));
        adapter.lzReceive(origin, bytes32(0), "payload", address(0), "");
    }

    function test_SetLane() public {
        vm.expectEmit(true, true, false, true, address(adapter));
        emit LaneSet(5, 500);

        vm.prank(owner);
        adapter.setLane(5, 500);

        assertEq(adapter.chainToEid(5), 500, "chainToEid mismatch");
        assertEq(adapter.eidToChain(500), 5, "eidToChain mismatch");
    }

    function test_OnlyOwnerSetsLane() public {
        vm.prank(address(0xdead));
        vm.expectRevert(Ownable.Unauthorized.selector);
        adapter.setLane(5, 500);
    }

    function test_DefaultExecutorOptions() public view {
        bytes memory expected = hex"0003010011010000000000000000000000000007a120";
        assertEq(adapter.executorOptions(), expected, "executorOptions mismatch");
    }

    function test_SetExecutorOptions() public {
        bytes memory newOptions = hex"00030100110100000000000000000000000000030d40";
        vm.expectEmit(true, true, true, true, address(adapter));
        emit LayerZeroAdapter.ExecutorOptionsSet(newOptions);

        vm.prank(owner);
        adapter.setExecutorOptions(newOptions);

        assertEq(adapter.executorOptions(), newOptions, "new executorOptions mismatch");
    }

    function test_OnlyOwnerSetsExecutorOptions() public {
        bytes memory newOptions = hex"00030100110100000000000000000000000000030d40";
        vm.prank(address(0xdead));
        vm.expectRevert(Ownable.Unauthorized.selector);
        adapter.setExecutorOptions(newOptions);
    }

    function test_LayerZeroDispatchedEventEmittedOnSend() public {
        MessageLib.Message memory m = MessageLib.Message({
            srcChainId: LOCAL_CHAIN_ID,
            dstChainId: REMOTE_CHAIN_ID,
            sender: address(this),
            receiver: address(receiver),
            nonce: 1,
            quorum: 1,
            payload: abi.encode("lz test")
        });
        bytes memory encoded = MessageLib.encode(m);
        uint256 sendValue = 0.05 ether;

        vm.deal(address(router), sendValue);
        vm.prank(address(router));

        bytes32 expectedHash = keccak256(encoded);

        vm.expectEmit(true, false, false, false);
        emit LayerZeroDispatched(expectedHash, bytes32(0), 1);

        adapter.sendMessage{value: sendValue}(REMOTE_CHAIN_ID, encoded);
    }
}
