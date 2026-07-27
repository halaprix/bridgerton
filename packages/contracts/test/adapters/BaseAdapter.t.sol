// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {Test} from "forge-std/Test.sol";
import {BaseAdapter} from "../../src/adapters/BaseAdapter.sol";
import {Router} from "../../src/Router.sol";
import {MockReceiver} from "../mocks/MockReceiver.sol";
import {MessageLib, MessageStatus} from "../../src/libraries/MessageLib.sol";
import {Ownable} from "solady/auth/Ownable.sol";

contract TestAdapter is BaseAdapter {
    uint64 public lastDstChainId;
    bytes public lastEncodedMessage;
    uint256 public lastValue;

    constructor(address router_, address owner_) BaseAdapter(router_, owner_) {}

    function _transport(uint64 dstChainId, bytes calldata encodedMessage) internal override {
        lastDstChainId = dstChainId;
        lastEncodedMessage = encodedMessage;
        lastValue = msg.value;
    }

    function estimateFee(uint64, bytes calldata) external pure override returns (uint256) {
        return 0;
    }

    function exposeDeliver(uint64 verifiedSrcChainId, bytes memory encodedMessage) external {
        _deliverToRouter(verifiedSrcChainId, encodedMessage);
    }

    function exposeCheckRemote(uint64 srcChainId, bytes32 claimed) external view {
        _checkRemote(srcChainId, claimed);
    }
}

contract BaseAdapterTest is Test {
    Router public router;
    TestAdapter public adapter;
    MockReceiver public receiver;

    uint64 public constant LOCAL_CHAIN_ID = 1;
    uint64 public constant DST_CHAIN_ID = 10;

    address public owner = address(0x10);
    address public keeper = address(0x20);

    function setUp() public {
        router = new Router(LOCAL_CHAIN_ID, owner, keeper);
        adapter = new TestAdapter(address(router), owner);
        receiver = new MockReceiver();
        vm.prank(owner);
        router.setAdapter(address(adapter), true);
    }

    function test_RevertWhen_SendNotRouter() public {
        bytes memory payload = abi.encode("test");
        vm.expectRevert(BaseAdapter.NotRouter.selector);
        adapter.sendMessage(DST_CHAIN_ID, payload);
    }

    function test_RevertWhen_NoRemoteConfigured() public {
        bytes memory payload = abi.encode("test");
        vm.prank(address(router));
        vm.expectRevert(abi.encodeWithSelector(BaseAdapter.RemoteNotConfigured.selector, DST_CHAIN_ID));
        adapter.sendMessage(DST_CHAIN_ID, payload);
    }

    function test_SendCallsTransport() public {
        bytes32 remote = bytes32(uint256(0x1234));
        vm.prank(owner);
        adapter.setRemote(DST_CHAIN_ID, remote);

        bytes memory payload = abi.encode("test payload");
        uint256 sendValue = 0.1 ether;
        vm.deal(address(router), sendValue);

        vm.prank(address(router));
        adapter.sendMessage{value: sendValue}(DST_CHAIN_ID, payload);

        assertEq(adapter.lastDstChainId(), DST_CHAIN_ID, "lastDstChainId mismatch");
        assertEq(keccak256(adapter.lastEncodedMessage()), keccak256(payload), "lastEncodedMessage mismatch");
        assertEq(adapter.lastValue(), sendValue, "lastValue mismatch");
    }

    function test_DeliverToRouterDecodesAndDelivers() public {
        MessageLib.Message memory m = MessageLib.Message({
            srcChainId: 10,
            dstChainId: LOCAL_CHAIN_ID,
            sender: address(0x1),
            receiver: address(receiver),
            nonce: 1,
            quorum: 1,
            payload: abi.encode("deliver test")
        });

        bytes memory encoded = MessageLib.encode(m);
        adapter.exposeDeliver(m.srcChainId, encoded);

        bytes32 id = MessageLib.id(m);
        assertEq(uint8(router.statusOf(id)), uint8(MessageStatus.Delivered), "Status should be Delivered");
    }

    function test_RevertWhen_DeliverToRouterSourceChainMismatch() public {
        MessageLib.Message memory m = MessageLib.Message({
            srcChainId: 10,
            dstChainId: LOCAL_CHAIN_ID,
            sender: address(0x1),
            receiver: address(receiver),
            nonce: 2,
            quorum: 1,
            payload: abi.encode("mismatch test")
        });

        bytes memory encoded = MessageLib.encode(m);
        uint64 verifiedSrcChainId = 20;

        vm.expectRevert(
            abi.encodeWithSelector(BaseAdapter.SourceChainMismatch.selector, m.srcChainId, verifiedSrcChainId)
        );
        adapter.exposeDeliver(verifiedSrcChainId, encoded);

        bytes32 id = MessageLib.id(m);
        assertEq(uint8(router.statusOf(id)), uint8(MessageStatus.None), "Message should not be delivered");
    }

    function test_CheckRemote() public {
        bytes32 remote = bytes32(uint256(0xabc));
        vm.prank(owner);
        adapter.setRemote(10, remote);

        // Matching remote passes without reverting
        adapter.exposeCheckRemote(10, remote);

        // Zero claimed remote reverts UntrustedRemote
        vm.expectRevert(BaseAdapter.UntrustedRemote.selector);
        adapter.exposeCheckRemote(10, bytes32(0));

        // Unconfigured chain ID reverts UntrustedRemote
        vm.expectRevert(BaseAdapter.UntrustedRemote.selector);
        adapter.exposeCheckRemote(20, remote);

        // Mismatched remote reverts UntrustedRemote
        vm.expectRevert(BaseAdapter.UntrustedRemote.selector);
        adapter.exposeCheckRemote(10, bytes32(uint256(0xdef)));
    }

    function test_OnlyOwnerSetsRemote() public {
        address nonOwner = address(0xdead);
        vm.prank(nonOwner);
        vm.expectRevert(Ownable.Unauthorized.selector);
        adapter.setRemote(DST_CHAIN_ID, bytes32(uint256(123)));
    }
}
