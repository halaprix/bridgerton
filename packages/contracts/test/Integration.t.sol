// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {Test} from "forge-std/Test.sol";
import {Router} from "../src/Router.sol";
import {BaseAdapter} from "../src/adapters/BaseAdapter.sol";
import {MockReceiver} from "./mocks/MockReceiver.sol";
import {MessageLib, MessageStatus} from "../src/libraries/MessageLib.sol";
import {ECDSA} from "solady/utils/ECDSA.sol";

/// @title LoopbackAdapter
/// @notice Synchronous in-memory adapter for integration testing between two Routers.
contract LoopbackAdapter is BaseAdapter {
    LoopbackAdapter public peer;
    bool public dropMessages;

    error UntrustedPeer();

    constructor(address routerLocal, address owner) BaseAdapter(routerLocal, owner) {}

    function setPeer(LoopbackAdapter peer_) external onlyOwner {
        peer = peer_;
    }

    function setDropMessages(bool drop_) external onlyOwner {
        dropMessages = drop_;
    }

    function _transport(
        uint64,
        /* dstChainId */
        bytes calldata encodedMessage
    )
        internal
        override
    {
        if (dropMessages) {
            return;
        }
        peer.receiveLoopback(encodedMessage);
    }

    function receiveLoopback(bytes calldata m) external {
        if (msg.sender != address(peer)) {
            revert UntrustedPeer();
        }
        uint64 verifiedSrcChainId = Router(address(peer.router())).localChainId();
        _deliverToRouter(verifiedSrcChainId, m);
    }

    function estimateFee(
        uint64,
        /* dstChainId */
        bytes calldata /* message */
    )
        external
        pure
        override
        returns (uint256)
    {
        return 0;
    }
}

contract IntegrationTest is Test {
    Router public routerA;
    Router public routerB;

    LoopbackAdapter public adapterA1;
    LoopbackAdapter public adapterB1;

    MockReceiver public receiverB;

    uint64 public constant CHAIN_A = 1;
    uint64 public constant CHAIN_B = 2;

    uint256 public constant KEEPER_PK = 0xA11CE;
    address public keeper;
    address public owner = address(0x10);
    address public userA = address(0x20);

    event MessageSent(
        bytes32 indexed messageId,
        uint64 indexed dstChainId,
        address indexed sender,
        address receiver,
        address adapter,
        uint64 nonce
    );
    event MessageReceived(bytes32 indexed messageId, uint64 indexed srcChainId, address indexed receiver);
    event MessageExecuted(bytes32 indexed messageId, uint64 indexed srcChainId, bool success, bytes32 returnDataHash);
    event MessageAcknowledged(bytes32 indexed messageId, bool success);
    event MessageRetried(bytes32 indexed messageId, address indexed adapter);

    function setUp() public {
        keeper = vm.addr(KEEPER_PK);

        vm.startPrank(owner);
        routerA = new Router(CHAIN_A, owner, keeper);
        routerB = new Router(CHAIN_B, owner, keeper);

        adapterA1 = new LoopbackAdapter(address(routerA), owner);
        adapterB1 = new LoopbackAdapter(address(routerB), owner);

        adapterA1.setPeer(adapterB1);
        adapterB1.setPeer(adapterA1);

        adapterA1.setRemote(CHAIN_B, bytes32(uint256(uint160(address(adapterB1)))));
        adapterB1.setRemote(CHAIN_A, bytes32(uint256(uint160(address(adapterA1)))));

        routerA.setAdapter(address(adapterA1), true);
        routerB.setAdapter(address(adapterB1), true);
        vm.stopPrank();

        receiverB = new MockReceiver();
    }

    function _signReceipt(MessageLib.Receipt memory r) internal pure returns (bytes[] memory sigs) {
        bytes32 digest = MessageLib.receiptDigest(r);
        bytes32 ethSignedDigest = ECDSA.toEthSignedMessageHash(digest);
        (uint8 v, bytes32 rSig, bytes32 sSig) = vm.sign(KEEPER_PK, ethSignedDigest);
        sigs = new bytes[](1);
        sigs[0] = abi.encodePacked(rSig, sSig, v);
    }

    function test_FullLifecycle_Delivered_ThenAcked() public {
        bytes memory payload = abi.encode("hello chain B");

        vm.prank(userA);
        bytes32 messageId = routerA.sendMessage(CHAIN_B, address(receiverB), payload, address(adapterA1));

        assertEq(uint8(routerA.statusOf(messageId)), uint8(MessageStatus.Sent));
        assertEq(uint8(routerB.statusOf(messageId)), uint8(MessageStatus.Delivered));

        MessageLib.Receipt memory rB = routerB.receiptOf(messageId);
        assertEq(rB.messageId, messageId);
        assertEq(rB.dstChainId, CHAIN_B);
        assertTrue(rB.success);
        assertEq(rB.returnDataHash, keccak256(abi.encode("ok")));

        bytes[] memory sig = _signReceipt(rB);

        vm.expectEmit(true, true, true, true);
        emit MessageAcknowledged(messageId, true);

        routerA.acknowledge(rB, sig);

        assertEq(uint8(routerA.statusOf(messageId)), uint8(MessageStatus.Acknowledged));
        MessageLib.Receipt memory rA = routerA.receiptOf(messageId);
        assertEq(rA.messageId, messageId);
        assertEq(rA.dstChainId, CHAIN_B);
        assertTrue(rA.success);
        assertEq(rA.returnDataHash, keccak256(abi.encode("ok")));
    }

    function test_FullLifecycle_FailedReceiver() public {
        receiverB.setShouldRevert(true);
        bytes memory payload = abi.encode("reverting payload");

        vm.prank(userA);
        bytes32 messageId = routerA.sendMessage(CHAIN_B, address(receiverB), payload, address(adapterA1));

        assertEq(uint8(routerA.statusOf(messageId)), uint8(MessageStatus.Sent));
        assertEq(uint8(routerB.statusOf(messageId)), uint8(MessageStatus.Delivered));

        MessageLib.Receipt memory rB = routerB.receiptOf(messageId);
        assertEq(rB.messageId, messageId);
        assertEq(rB.dstChainId, CHAIN_B);
        assertFalse(rB.success);
        assertEq(rB.returnDataHash, bytes32(0));

        bytes[] memory sig = _signReceipt(rB);

        routerA.acknowledge(rB, sig);

        assertEq(uint8(routerA.statusOf(messageId)), uint8(MessageStatus.Acknowledged));
        MessageLib.Receipt memory rA = routerA.receiptOf(messageId);
        assertFalse(rA.success);
    }

    function test_RetryLifecycle_SecondAdapterDelivers() public {
        vm.startPrank(owner);
        LoopbackAdapter adapterA2 = new LoopbackAdapter(address(routerA), owner);
        LoopbackAdapter adapterB2 = new LoopbackAdapter(address(routerB), owner);

        adapterA2.setPeer(adapterB2);
        adapterB2.setPeer(adapterA2);

        adapterA2.setRemote(CHAIN_B, bytes32(uint256(uint160(address(adapterB2)))));
        adapterB2.setRemote(CHAIN_A, bytes32(uint256(uint160(address(adapterA2)))));

        routerA.setAdapter(address(adapterA2), true);
        routerB.setAdapter(address(adapterB2), true);

        adapterA1.setDropMessages(true);
        vm.stopPrank();

        bytes memory payload = abi.encode("retry payload");

        vm.prank(userA);
        bytes32 messageId = routerA.sendMessage(CHAIN_B, address(receiverB), payload, address(adapterA1));

        assertEq(uint8(routerA.statusOf(messageId)), uint8(MessageStatus.Sent));
        assertEq(uint8(routerB.statusOf(messageId)), uint8(MessageStatus.None));

        MessageLib.Message memory msgToRetry = MessageLib.Message({
            srcChainId: CHAIN_A,
            dstChainId: CHAIN_B,
            sender: userA,
            receiver: address(receiverB),
            nonce: 1,
            quorum: 1,
            payload: payload
        });
        assertEq(MessageLib.id(msgToRetry), messageId);

        vm.prank(userA);
        routerA.retryMessage(msgToRetry, address(adapterA2));

        assertEq(uint8(routerB.statusOf(messageId)), uint8(MessageStatus.Delivered));

        MessageLib.Receipt memory rB = routerB.receiptOf(messageId);
        assertTrue(rB.success);

        bytes[] memory sig = _signReceipt(rB);
        routerA.acknowledge(rB, sig);

        assertEq(uint8(routerA.statusOf(messageId)), uint8(MessageStatus.Acknowledged));
    }

    function test_Replay_EveryStage() public {
        bytes memory payload = abi.encode("replay test");

        vm.prank(userA);
        bytes32 messageId = routerA.sendMessage(CHAIN_B, address(receiverB), payload, address(adapterA1));

        MessageLib.Receipt memory rB = routerB.receiptOf(messageId);
        bytes[] memory sig = _signReceipt(rB);

        routerA.acknowledge(rB, sig);
        assertEq(uint8(routerA.statusOf(messageId)), uint8(MessageStatus.Acknowledged));

        MessageLib.Message memory m = MessageLib.Message({
            srcChainId: CHAIN_A,
            dstChainId: CHAIN_B,
            sender: userA,
            receiver: address(receiverB),
            nonce: 1,
            quorum: 1,
            payload: payload
        });

        // 1. Re-deliver same message on RouterB -> AlreadyDelivered
        vm.prank(address(adapterB1));
        vm.expectRevert(Router.AlreadyDelivered.selector);
        routerB.deliver(m);

        // 2. Re-acknowledge on RouterA -> InvalidStatus
        vm.expectRevert(Router.InvalidStatus.selector);
        routerA.acknowledge(rB, sig);

        // 3. Re-send same payload creates a NEW nonce hence NEW id
        vm.prank(userA);
        bytes32 newId = routerA.sendMessage(CHAIN_B, address(receiverB), payload, address(adapterA1));
        assertTrue(newId != messageId);
    }

    function test_CrossTalk_WrongChainDelivery() public {
        // A message built for dstChainId 3 delivered to RouterB (chainId 2).
        // RouterB enforces that dstChainId matches localChainId (reverting with WrongDestinationChain).
        uint64 wrongDstChainId = 3;
        bytes memory payload = abi.encode("wrong chain");

        MessageLib.Message memory m = MessageLib.Message({
            srcChainId: CHAIN_A,
            dstChainId: wrongDstChainId,
            sender: userA,
            receiver: address(receiverB),
            nonce: 99,
            quorum: 1,
            payload: payload
        });

        vm.prank(address(adapterB1));
        vm.expectRevert(Router.WrongDestinationChain.selector);
        routerB.deliver(m);
    }

    /// @dev Deploys and wires an additional loopback adapter pair between routerA and routerB.
    function _newAdapterPair() internal returns (LoopbackAdapter a, LoopbackAdapter b) {
        vm.startPrank(owner);
        a = new LoopbackAdapter(address(routerA), owner);
        b = new LoopbackAdapter(address(routerB), owner);

        a.setPeer(b);
        b.setPeer(a);

        a.setRemote(CHAIN_B, bytes32(uint256(uint160(address(b)))));
        b.setRemote(CHAIN_A, bytes32(uint256(uint160(address(a)))));

        routerA.setAdapter(address(a), true);
        routerB.setAdapter(address(b), true);
        vm.stopPrank();
    }

    function test_QuorumLifecycle_TwoOfTwo_MultisigAck() public {
        (LoopbackAdapter adapterA2,) = _newAdapterPair();

        // Rotate routerA to a 2-of-3 keeper set.
        uint256[3] memory pks = [uint256(0xA11CE), uint256(0xB0B), uint256(0xCA401)];
        address[] memory keeperSet = new address[](3);
        for (uint256 i = 0; i < 3; i++) {
            keeperSet[i] = vm.addr(pks[i]);
        }
        vm.prank(owner);
        routerA.setKeepers(keeperSet, 2);

        // RouterB requires at least 2 deliveries for any inbound message.
        vm.prank(owner);
        routerB.setMinQuorum(2);

        address[] memory adapters = new address[](2);
        adapters[0] = address(adapterA1);
        adapters[1] = address(adapterA2);
        uint256[] memory fees = new uint256[](2);

        bytes memory payload = abi.encode("quorum hello");
        vm.prank(userA);
        bytes32 messageId = routerA.sendMessage(CHAIN_B, address(receiverB), payload, adapters, 2, fees);

        // Both loopback adapters delivered synchronously: quorum met, executed once.
        assertEq(routerB.deliveryCountOf(messageId), 2);
        assertEq(uint8(routerB.statusOf(messageId)), uint8(MessageStatus.Delivered));

        MessageLib.Receipt memory rB = routerB.receiptOf(messageId);
        assertTrue(rB.success);

        // 2-of-3 multisig acknowledgment, signatures sorted by ascending signer.
        bytes32 digest = ECDSA.toEthSignedMessageHash(MessageLib.receiptDigest(rB));
        uint256 pkLow = keeperSet[0] < keeperSet[1] ? pks[0] : pks[1];
        uint256 pkHigh = keeperSet[0] < keeperSet[1] ? pks[1] : pks[0];
        bytes[] memory sigs = new bytes[](2);
        (uint8 v1, bytes32 r1, bytes32 s1) = vm.sign(pkLow, digest);
        sigs[0] = abi.encodePacked(r1, s1, v1);
        (uint8 v2, bytes32 r2, bytes32 s2) = vm.sign(pkHigh, digest);
        sigs[1] = abi.encodePacked(r2, s2, v2);

        routerA.acknowledge(rB, sigs);
        assertEq(uint8(routerA.statusOf(messageId)), uint8(MessageStatus.Acknowledged));
    }

    function test_QuorumFailover_RetryViaThirdAdapterFulfillsQuorum() public {
        (LoopbackAdapter adapterA2,) = _newAdapterPair();
        (LoopbackAdapter adapterA3,) = _newAdapterPair();

        // Bridge 2 goes down before the send.
        vm.prank(owner);
        adapterA2.setDropMessages(true);

        address[] memory adapters = new address[](2);
        adapters[0] = address(adapterA1);
        adapters[1] = address(adapterA2);
        uint256[] memory fees = new uint256[](2);

        bytes memory payload = abi.encode("failover payload");
        vm.prank(userA);
        bytes32 messageId = routerA.sendMessage(CHAIN_B, address(receiverB), payload, adapters, 2, fees);

        // Only adapter 1 delivered: quorum stalls at 1 of 2, no execution.
        assertEq(routerB.deliveryCountOf(messageId), 1);
        assertEq(uint8(routerB.statusOf(messageId)), uint8(MessageStatus.None));

        // Anyone (the keeper in production) retries the exact message via a healthy third adapter.
        MessageLib.Message memory m = MessageLib.Message({
            srcChainId: CHAIN_A,
            dstChainId: CHAIN_B,
            sender: userA,
            receiver: address(receiverB),
            nonce: 1,
            quorum: 2,
            payload: payload
        });
        assertEq(MessageLib.id(m), messageId);

        vm.prank(address(0xFEE1600D));
        routerA.retryMessage(m, address(adapterA3));

        // Quorum fulfilled through the substitute bridge; executed exactly once.
        assertEq(routerB.deliveryCountOf(messageId), 2);
        assertEq(uint8(routerB.statusOf(messageId)), uint8(MessageStatus.Delivered));

        MessageLib.Receipt memory rB = routerB.receiptOf(messageId);
        bytes[] memory sig = _signReceipt(rB);
        routerA.acknowledge(rB, sig);
        assertEq(uint8(routerA.statusOf(messageId)), uint8(MessageStatus.Acknowledged));
    }
}
