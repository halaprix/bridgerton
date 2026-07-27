// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {Test} from "forge-std/Test.sol";
import {
    CCIPAdapter,
    ICCIPRouterClient,
    EVM2AnyMessage,
    Any2EVMMessage,
    EVMTokenAmount
} from "../../src/adapters/CCIPAdapter.sol";
import {BaseAdapter} from "../../src/adapters/BaseAdapter.sol";
import {Router} from "../../src/Router.sol";
import {MockReceiver} from "../mocks/MockReceiver.sol";
import {MockCCIPRouter} from "../mocks/MockCCIPRouter.sol";
import {MessageLib, MessageStatus} from "../../src/libraries/MessageLib.sol";
import {Ownable} from "solady/auth/Ownable.sol";

/// @title CCIPAdapterTest
/// @notice Unit tests for CCIPAdapter transport functionality.
contract CCIPAdapterTest is Test {
    Router public router;
    CCIPAdapter public adapter;
    MockCCIPRouter public mockCcipRouter;
    MockReceiver public receiver;

    uint64 public constant LOCAL_CHAIN_ID = 1;
    uint64 public constant DST_CHAIN_ID = 2;
    uint64 public constant CCIP_SELECTOR = 5009297550715157269;

    address public owner = address(0x10);
    address public keeper = address(0x20);
    address public remoteAdapterAddr = address(0x1234);

    event LaneSet(uint64 indexed chainId, uint64 indexed selector);
    event CCIPDispatched(bytes32 indexed encodedMessageHash, bytes32 indexed ccipMessageId);

    function setUp() public {
        router = new Router(LOCAL_CHAIN_ID, owner, keeper);
        mockCcipRouter = new MockCCIPRouter();
        adapter = new CCIPAdapter(address(router), address(mockCcipRouter), owner);
        receiver = new MockReceiver();

        vm.startPrank(owner);
        router.setAdapter(address(adapter), true);
        adapter.setLane(DST_CHAIN_ID, CCIP_SELECTOR);
        adapter.setRemote(DST_CHAIN_ID, bytes32(uint256(uint160(remoteAdapterAddr))));
        vm.stopPrank();
    }

    function test_SetLane() public {
        uint64 newChainId = 3;
        uint64 newSelector = 123456789;

        vm.expectEmit(true, true, false, false);
        emit LaneSet(newChainId, newSelector);

        vm.prank(owner);
        adapter.setLane(newChainId, newSelector);

        assertEq(adapter.chainToSelector(newChainId), newSelector);
        assertEq(adapter.selectorToChain(newSelector), newChainId);
    }

    function test_RevertWhen_OnlyOwnerSetsLane() public {
        vm.prank(address(0xdead));
        vm.expectRevert(Ownable.Unauthorized.selector);
        adapter.setLane(3, 9999);
    }

    function test_SendTransportsViaCcipRouter() public {
        MessageLib.Message memory m = MessageLib.Message({
            srcChainId: LOCAL_CHAIN_ID,
            dstChainId: DST_CHAIN_ID,
            sender: address(this),
            receiver: address(receiver),
            nonce: 1,
            quorum: 1,
            payload: abi.encode("ccip test")
        });
        bytes memory encoded = MessageLib.encode(m);
        uint256 sendValue = 0.01 ether;

        vm.deal(address(router), sendValue);
        vm.prank(address(router));
        adapter.sendMessage{value: sendValue}(DST_CHAIN_ID, encoded);

        assertEq(mockCcipRouter.lastSelector(), CCIP_SELECTOR);
        assertEq(keccak256(mockCcipRouter.lastData()), keccak256(encoded));
        address decodedReceiver = abi.decode(mockCcipRouter.lastReceiver(), (address));
        assertEq(decodedReceiver, remoteAdapterAddr);
        assertEq(mockCcipRouter.lastValue(), sendValue);
    }

    function test_EstimateFeeDelegatesToCcipRouter() public {
        bytes memory payload = abi.encode("fee test");
        uint256 fee = adapter.estimateFee(DST_CHAIN_ID, payload);
        assertEq(fee, 0.005 ether);
    }

    function test_RevertWhen_NoLane() public {
        bytes memory payload = abi.encode("test");
        uint64 unconfiguredChainId = 99;

        vm.prank(owner);
        adapter.setRemote(unconfiguredChainId, bytes32(uint256(0x5678)));

        vm.prank(address(router));
        vm.expectRevert(abi.encodeWithSelector(CCIPAdapter.LaneNotConfigured.selector, unconfiguredChainId));
        adapter.sendMessage(unconfiguredChainId, payload);
    }

    function test_InboundDeliversToRouter() public {
        MessageLib.Message memory m = MessageLib.Message({
            srcChainId: DST_CHAIN_ID,
            dstChainId: LOCAL_CHAIN_ID,
            sender: address(0xAA),
            receiver: address(receiver),
            nonce: 1,
            quorum: 1,
            payload: abi.encode("inbound test")
        });
        bytes memory encoded = MessageLib.encode(m);

        Any2EVMMessage memory message = Any2EVMMessage({
            messageId: bytes32(uint256(1)),
            sourceChainSelector: CCIP_SELECTOR,
            sender: abi.encode(remoteAdapterAddr),
            data: encoded,
            destTokenAmounts: new EVMTokenAmount[](0)
        });

        vm.prank(address(mockCcipRouter));
        adapter.ccipReceive(message);

        bytes32 id = MessageLib.id(m);
        assertEq(uint8(router.statusOf(id)), uint8(MessageStatus.Delivered));
    }

    function test_RevertWhen_PayloadSourceChainMismatchesVerifiedLane() public {
        uint64 claimedSrcChainId = 777;
        MessageLib.Message memory m = MessageLib.Message({
            srcChainId: claimedSrcChainId,
            dstChainId: LOCAL_CHAIN_ID,
            sender: address(0xAA),
            receiver: address(receiver),
            nonce: 1,
            quorum: 1,
            payload: abi.encode("spoofed source chain")
        });
        bytes memory encoded = MessageLib.encode(m);

        // Transport-level metadata (CCIP selector -> sender) verifies as the configured DST_CHAIN_ID lane,
        // but the payload itself claims a different srcChainId.
        Any2EVMMessage memory message = Any2EVMMessage({
            messageId: bytes32(uint256(1)),
            sourceChainSelector: CCIP_SELECTOR,
            sender: abi.encode(remoteAdapterAddr),
            data: encoded,
            destTokenAmounts: new EVMTokenAmount[](0)
        });

        vm.prank(address(mockCcipRouter));
        vm.expectRevert(
            abi.encodeWithSelector(BaseAdapter.SourceChainMismatch.selector, claimedSrcChainId, DST_CHAIN_ID)
        );
        adapter.ccipReceive(message);

        bytes32 id = MessageLib.id(m);
        assertEq(uint8(router.statusOf(id)), uint8(MessageStatus.None), "Message should not be delivered");
    }

    function test_RevertWhen_InboundNotEndpoint() public {
        Any2EVMMessage memory message = Any2EVMMessage({
            messageId: bytes32(uint256(1)),
            sourceChainSelector: CCIP_SELECTOR,
            sender: abi.encode(remoteAdapterAddr),
            data: "",
            destTokenAmounts: new EVMTokenAmount[](0)
        });

        vm.prank(address(0xdead));
        vm.expectRevert(CCIPAdapter.NotEndpoint.selector);
        adapter.ccipReceive(message);
    }

    function test_RevertWhen_InboundUntrustedRemote() public {
        Any2EVMMessage memory message = Any2EVMMessage({
            messageId: bytes32(uint256(1)),
            sourceChainSelector: CCIP_SELECTOR,
            sender: abi.encode(address(0xbad)),
            data: "",
            destTokenAmounts: new EVMTokenAmount[](0)
        });

        vm.prank(address(mockCcipRouter));
        vm.expectRevert(BaseAdapter.UntrustedRemote.selector);
        adapter.ccipReceive(message);
    }

    function test_RevertWhen_InboundUnknownSelector() public {
        uint64 unknownSelector = 999999;
        Any2EVMMessage memory message = Any2EVMMessage({
            messageId: bytes32(uint256(1)),
            sourceChainSelector: unknownSelector,
            sender: abi.encode(remoteAdapterAddr),
            data: "",
            destTokenAmounts: new EVMTokenAmount[](0)
        });

        vm.prank(address(mockCcipRouter));
        vm.expectRevert(abi.encodeWithSelector(CCIPAdapter.LaneNotConfigured.selector, unknownSelector));
        adapter.ccipReceive(message);
    }

    function test_CCIPDispatchedEventEmittedOnSend() public {
        MessageLib.Message memory m = MessageLib.Message({
            srcChainId: LOCAL_CHAIN_ID,
            dstChainId: DST_CHAIN_ID,
            sender: address(this),
            receiver: address(receiver),
            nonce: 1,
            quorum: 1,
            payload: abi.encode("ccip test")
        });
        bytes memory encoded = MessageLib.encode(m);
        uint256 sendValue = 0.01 ether;

        vm.deal(address(router), sendValue);

        bytes32 expectedHash = keccak256(encoded);
        bytes32 expectedCcipId = mockCcipRouter.nextMessageId();

        vm.expectEmit(true, true, false, false);
        emit CCIPDispatched(expectedHash, expectedCcipId);

        vm.prank(address(router));
        adapter.sendMessage{value: sendValue}(DST_CHAIN_ID, encoded);
    }
}
