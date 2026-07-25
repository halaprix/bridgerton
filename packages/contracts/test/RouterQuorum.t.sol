// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {Test} from "forge-std/Test.sol";
import {Router} from "../src/Router.sol";
import {MockAdapter} from "./mocks/MockAdapter.sol";
import {MockReceiver} from "./mocks/MockReceiver.sol";
import {MessageLib, MessageStatus} from "../src/libraries/MessageLib.sol";
import {Ownable} from "solady/auth/Ownable.sol";

contract RouterQuorumTest is Test {
    Router public router;
    MockAdapter public adapter1;
    MockAdapter public adapter2;
    MockAdapter public adapter3;

    uint64 public constant LOCAL_CHAIN_ID = 1;
    uint64 public constant SRC_CHAIN_ID = 10;
    uint64 public constant DST_CHAIN_ID = 10;

    address public owner = address(0x10);
    address public keeper = address(0x20);
    MockReceiver public receiver;

    event MessageSent(
        bytes32 indexed messageId,
        uint64 indexed dstChainId,
        address indexed sender,
        address receiver,
        address adapter,
        uint64 nonce
    );
    event MessageDispatched(bytes32 indexed messageId, uint8 quorum, bytes message);
    event MessageReceived(bytes32 indexed messageId, uint64 indexed srcChainId, address indexed receiver);
    event MessageDeliveryProgress(bytes32 indexed messageId, address indexed adapter, uint8 count, uint8 threshold);
    event MessageExecuted(bytes32 indexed messageId, uint64 indexed srcChainId, bool success, bytes32 returnDataHash);
    event MinQuorumSet(uint8 minQuorum);

    function setUp() public {
        vm.prank(owner);
        router = new Router(LOCAL_CHAIN_ID, owner, keeper);
        receiver = new MockReceiver();

        adapter1 = new MockAdapter();
        adapter2 = new MockAdapter();
        adapter3 = new MockAdapter();

        vm.startPrank(owner);
        router.setAdapter(address(adapter1), true);
        router.setAdapter(address(adapter2), true);
        router.setAdapter(address(adapter3), true);
        vm.stopPrank();
    }

    function _adapters2() internal view returns (address[] memory a) {
        a = new address[](2);
        a[0] = address(adapter1);
        a[1] = address(adapter2);
    }

    function _fees(uint256 n, uint256 each) internal pure returns (uint256[] memory f) {
        f = new uint256[](n);
        for (uint256 i = 0; i < n; i++) {
            f[i] = each;
        }
    }

    function _inboundMessage(uint8 quorum) internal view returns (MessageLib.Message memory) {
        return MessageLib.Message({
            srcChainId: SRC_CHAIN_ID,
            dstChainId: LOCAL_CHAIN_ID,
            sender: address(0x123),
            receiver: address(receiver),
            nonce: 1,
            quorum: quorum,
            payload: abi.encode("quorum payload")
        });
    }

    // ---------------------------------------------------------------
    // Quorum send
    // ---------------------------------------------------------------

    function test_QuorumSend_FansOutToAllAdapters() public {
        bytes memory payload = abi.encode("fanout");

        bytes32 messageId = router.sendMessage(DST_CHAIN_ID, address(receiver), payload, _adapters2(), 2, _fees(2, 0));

        assertEq(adapter1.callCount(), 1, "adapter1 should be called");
        assertEq(adapter2.callCount(), 1, "adapter2 should be called");
        assertEq(adapter1.lastMessage(), adapter2.lastMessage(), "both adapters must carry identical bytes");

        MessageLib.Message memory decoded = MessageLib.decode(adapter1.lastMessage());
        assertEq(decoded.quorum, 2, "quorum field mismatch");
        assertEq(MessageLib.id(decoded), messageId, "encoded message must match id");
        assertEq(uint8(router.statusOf(messageId)), uint8(MessageStatus.Sent), "status should be Sent");
    }

    function test_QuorumSend_EmitsPerAdapterAndDispatched() public {
        bytes memory payload = abi.encode("events");

        MessageLib.Message memory m = MessageLib.Message({
            srcChainId: LOCAL_CHAIN_ID,
            dstChainId: DST_CHAIN_ID,
            sender: address(this),
            receiver: address(receiver),
            nonce: 1,
            quorum: 2,
            payload: payload
        });
        bytes32 expectedId = MessageLib.id(m);

        vm.expectEmit(true, true, true, true);
        emit MessageSent(expectedId, DST_CHAIN_ID, address(this), address(receiver), address(adapter1), 1);
        vm.expectEmit(true, true, true, true);
        emit MessageSent(expectedId, DST_CHAIN_ID, address(this), address(receiver), address(adapter2), 1);
        vm.expectEmit(true, true, true, true);
        emit MessageDispatched(expectedId, 2, MessageLib.encode(m));

        router.sendMessage(DST_CHAIN_ID, address(receiver), payload, _adapters2(), 2, _fees(2, 0));
    }

    function test_LegacySend_EmitsDispatchedWithQuorumOne() public {
        bytes memory payload = abi.encode("legacy");

        MessageLib.Message memory m = MessageLib.Message({
            srcChainId: LOCAL_CHAIN_ID,
            dstChainId: DST_CHAIN_ID,
            sender: address(this),
            receiver: address(receiver),
            nonce: 1,
            quorum: 1,
            payload: payload
        });

        vm.expectEmit(true, true, true, true);
        emit MessageDispatched(MessageLib.id(m), 1, MessageLib.encode(m));

        router.sendMessage(DST_CHAIN_ID, address(receiver), payload, address(adapter1));
    }

    function test_QuorumSend_SplitsFeesPerAdapter() public {
        uint256[] memory fees = new uint256[](2);
        fees[0] = 0.01 ether;
        fees[1] = 0.03 ether;
        vm.deal(address(this), 0.04 ether);

        router.sendMessage{value: 0.04 ether}(
            DST_CHAIN_ID, address(receiver), abi.encode("fees"), _adapters2(), 2, fees
        );

        assertEq(adapter1.lastValue(), 0.01 ether, "adapter1 fee mismatch");
        assertEq(adapter2.lastValue(), 0.03 ether, "adapter2 fee mismatch");
    }

    function test_RevertWhen_QuorumSend_FeeSumMismatch() public {
        vm.deal(address(this), 1 ether);
        vm.expectRevert(Router.InvalidFees.selector);
        router.sendMessage{value: 0.01 ether}(
            DST_CHAIN_ID, address(receiver), abi.encode("x"), _adapters2(), 2, _fees(2, 0)
        );
    }

    function test_RevertWhen_QuorumSend_FeeLengthMismatch() public {
        vm.expectRevert(Router.InvalidFees.selector);
        router.sendMessage(DST_CHAIN_ID, address(receiver), abi.encode("x"), _adapters2(), 2, _fees(3, 0));
    }

    function test_RevertWhen_QuorumSend_BadThreshold() public {
        vm.expectRevert(Router.InvalidQuorum.selector);
        router.sendMessage(DST_CHAIN_ID, address(receiver), abi.encode("x"), _adapters2(), 0, _fees(2, 0));

        vm.expectRevert(Router.InvalidQuorum.selector);
        router.sendMessage(DST_CHAIN_ID, address(receiver), abi.encode("x"), _adapters2(), 3, _fees(2, 0));
    }

    function test_RevertWhen_QuorumSend_EmptyOrOversizedAdapterSet() public {
        address[] memory none = new address[](0);
        vm.expectRevert(Router.InvalidQuorum.selector);
        router.sendMessage(DST_CHAIN_ID, address(receiver), abi.encode("x"), none, 1, _fees(0, 0));

        address[] memory many = new address[](9);
        for (uint256 i = 0; i < 9; i++) {
            many[i] = address(adapter1);
        }
        vm.expectRevert(Router.InvalidQuorum.selector);
        router.sendMessage(DST_CHAIN_ID, address(receiver), abi.encode("x"), many, 1, _fees(9, 0));
    }

    function test_RevertWhen_QuorumSend_DuplicateAdapter() public {
        address[] memory dup = new address[](2);
        dup[0] = address(adapter1);
        dup[1] = address(adapter1);
        vm.expectRevert(Router.DuplicateAdapter.selector);
        router.sendMessage(DST_CHAIN_ID, address(receiver), abi.encode("x"), dup, 2, _fees(2, 0));
    }

    function test_RevertWhen_QuorumSend_AdapterNotAllowed() public {
        address[] memory bad = new address[](2);
        bad[0] = address(adapter1);
        bad[1] = address(0x999);
        vm.expectRevert(Router.AdapterNotAllowed.selector);
        router.sendMessage(DST_CHAIN_ID, address(receiver), abi.encode("x"), bad, 2, _fees(2, 0));
    }

    // ---------------------------------------------------------------
    // Vote-counting deliver
    // ---------------------------------------------------------------

    function test_Deliver_FirstVoteDoesNotExecute() public {
        MessageLib.Message memory m = _inboundMessage(2);
        bytes32 id = MessageLib.id(m);

        vm.expectEmit(true, true, true, true);
        emit MessageDeliveryProgress(id, address(adapter1), 1, 2);

        vm.prank(address(adapter1));
        router.deliver(m);

        assertEq(uint8(router.statusOf(id)), uint8(MessageStatus.None), "must not execute below quorum");
        assertEq(router.deliveryCountOf(id), 1, "delivery count mismatch");
        assertEq(receiver.lastMessageId(), bytes32(0), "receiver must not have been called");
    }

    function test_Deliver_QuorumVoteExecutesExactlyOnce() public {
        MessageLib.Message memory m = _inboundMessage(2);
        bytes32 id = MessageLib.id(m);

        vm.prank(address(adapter1));
        router.deliver(m);

        vm.expectEmit(true, true, true, true);
        emit MessageDeliveryProgress(id, address(adapter2), 2, 2);
        vm.expectEmit(true, true, true, true);
        emit MessageReceived(id, SRC_CHAIN_ID, address(receiver));
        vm.expectEmit(true, true, true, true);
        emit MessageExecuted(id, SRC_CHAIN_ID, true, keccak256(abi.encode("ok")));

        vm.prank(address(adapter2));
        router.deliver(m);

        assertEq(uint8(router.statusOf(id)), uint8(MessageStatus.Delivered), "status should be Delivered");
        assertEq(router.deliveryCountOf(id), 2, "delivery count mismatch");
        assertEq(receiver.lastMessageId(), id, "receiver should have executed");

        MessageLib.Receipt memory r = router.receiptOf(id);
        assertEq(r.messageId, id, "receipt messageId mismatch");
        assertTrue(r.success, "receipt success mismatch");
    }

    function test_Deliver_LateVoteAfterExecutionIsSilentlyAccepted() public {
        MessageLib.Message memory m = _inboundMessage(2);
        bytes32 id = MessageLib.id(m);

        vm.prank(address(adapter1));
        router.deliver(m);
        vm.prank(address(adapter2));
        router.deliver(m);

        assertEq(uint8(router.statusOf(id)), uint8(MessageStatus.Delivered));

        // Third adapter delivers after execution: counted, no revert, no re-execution.
        vm.prank(address(adapter3));
        router.deliver(m);

        assertEq(router.deliveryCountOf(id), 3, "late vote should still be counted");
        assertEq(uint8(router.statusOf(id)), uint8(MessageStatus.Delivered), "status unchanged");
    }

    function test_RevertWhen_SameAdapterVotesTwice() public {
        MessageLib.Message memory m = _inboundMessage(2);

        vm.prank(address(adapter1));
        router.deliver(m);

        vm.prank(address(adapter1));
        vm.expectRevert(Router.AlreadyDelivered.selector);
        router.deliver(m);
    }

    function test_TamperedMessageLandsInDifferentIdBucket() public {
        MessageLib.Message memory honest = _inboundMessage(2);
        bytes32 honestId = MessageLib.id(honest);

        // A compromised adapter lowers the threshold to 1 hoping to execute alone.
        MessageLib.Message memory tampered = _inboundMessage(1);
        bytes32 tamperedId = MessageLib.id(tampered);
        assertTrue(tamperedId != honestId, "tampering must change the message id");

        vm.prank(address(adapter1));
        router.deliver(tampered);

        // The tampered id executed in its own bucket; the honest message is unaffected.
        assertEq(router.deliveryCountOf(honestId), 0, "honest message must be unaffected");
        assertEq(uint8(router.statusOf(honestId)), uint8(MessageStatus.None), "honest message must not execute");

        // The honest quorum still completes independently.
        vm.prank(address(adapter2));
        router.deliver(honest);
        vm.prank(address(adapter3));
        router.deliver(honest);
        assertEq(uint8(router.statusOf(honestId)), uint8(MessageStatus.Delivered), "honest message should execute");
    }

    // ---------------------------------------------------------------
    // minQuorum floor
    // ---------------------------------------------------------------

    function test_SetMinQuorum_RejectsBelowFloorDeliveries() public {
        vm.expectEmit(true, true, true, true);
        emit MinQuorumSet(2);
        vm.prank(owner);
        router.setMinQuorum(2);

        assertEq(router.minQuorum(), 2, "minQuorum getter mismatch");

        MessageLib.Message memory m = _inboundMessage(1);
        vm.prank(address(adapter1));
        vm.expectRevert(Router.InvalidQuorum.selector);
        router.deliver(m);

        // A message meeting the floor still flows.
        MessageLib.Message memory ok = _inboundMessage(2);
        vm.prank(address(adapter1));
        router.deliver(ok);
        assertEq(router.deliveryCountOf(MessageLib.id(ok)), 1);
    }

    function test_RevertWhen_SetMinQuorumZero() public {
        vm.prank(owner);
        vm.expectRevert(Router.InvalidQuorum.selector);
        router.setMinQuorum(0);
    }

    function test_OnlyOwnerSetsMinQuorum() public {
        vm.prank(address(0xdead));
        vm.expectRevert(Ownable.Unauthorized.selector);
        router.setMinQuorum(2);
    }
}
