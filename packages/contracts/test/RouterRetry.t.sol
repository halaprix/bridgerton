// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {Test} from "forge-std/Test.sol";
import {Router} from "../src/Router.sol";
import {MockAdapter} from "./mocks/MockAdapter.sol";
import {MessageLib, MessageStatus} from "../src/libraries/MessageLib.sol";
import {ECDSA} from "solady/utils/ECDSA.sol";

contract RouterRetryTest is Test {
    Router public router;
    MockAdapter public adapter1;
    MockAdapter public adapter2;

    uint64 public constant LOCAL_CHAIN_ID = 1;
    uint64 public constant DST_CHAIN_ID = 10;

    uint256 public constant KEEPER_PK = 0xA11CE;
    address public keeper;
    address public owner = address(0x10);
    address public receiver = address(0x30);

    MessageLib.Message public sentMessage;
    bytes32 public sentMessageId;

    event MessageRetried(bytes32 indexed messageId, address indexed adapter);

    function setUp() public {
        keeper = vm.addr(KEEPER_PK);
        vm.prank(owner);
        router = new Router(LOCAL_CHAIN_ID, owner, keeper);

        adapter1 = new MockAdapter();
        adapter2 = new MockAdapter();

        vm.startPrank(owner);
        router.setAdapter(address(adapter1), true);
        router.setAdapter(address(adapter2), true);
        vm.stopPrank();

        bytes memory payload = abi.encode("retry payload");
        sentMessageId = router.sendMessage(DST_CHAIN_ID, receiver, payload, address(adapter1));

        sentMessage = MessageLib.Message({
            srcChainId: LOCAL_CHAIN_ID,
            dstChainId: DST_CHAIN_ID,
            sender: address(this),
            receiver: receiver,
            nonce: 1,
            quorum: 1,
            payload: payload
        });

        assertEq(MessageLib.id(sentMessage), sentMessageId, "Reconstructed MessageLib.id must match sentMessageId");
    }

    function test_RetryResendsSameId_DifferentAdapter() public {
        vm.expectEmit(true, true, false, true);
        emit MessageRetried(sentMessageId, address(adapter2));

        router.retryMessage(sentMessage, address(adapter2));

        assertEq(adapter2.callCount(), 1, "Adapter2 should be called once");
        assertEq(adapter2.lastDstChainId(), DST_CHAIN_ID, "Destination chain ID mismatch");

        bytes memory lastMsg = adapter2.lastMessage();
        MessageLib.Message memory decoded = MessageLib.decode(lastMsg);
        assertEq(MessageLib.id(decoded), sentMessageId, "Decoded message ID mismatch");

        assertEq(uint8(router.statusOf(sentMessageId)), uint8(MessageStatus.Sent), "Status should remain Sent");
    }

    function test_RetryForwardsFee() public {
        uint256 fee = 0.05 ether;
        vm.deal(address(this), fee);

        router.retryMessage{value: fee}(sentMessage, address(adapter2));

        assertEq(adapter2.lastValue(), fee, "Adapter2 should receive forwarded fee");
    }

    function test_RevertWhen_RetryAcknowledged() public {
        MessageLib.Receipt memory r = MessageLib.Receipt({
            messageId: sentMessageId, dstChainId: DST_CHAIN_ID, success: true, returnDataHash: keccak256("result")
        });

        bytes32 digest = MessageLib.receiptDigest(r);
        bytes32 ethSignedDigest = ECDSA.toEthSignedMessageHash(digest);
        (uint8 v, bytes32 rSig, bytes32 sSig) = vm.sign(KEEPER_PK, ethSignedDigest);
        bytes memory signature = abi.encodePacked(rSig, sSig, v);

        bytes[] memory sigs = new bytes[](1);
        sigs[0] = signature;
        router.acknowledge(r, sigs);
        assertEq(uint8(router.statusOf(sentMessageId)), uint8(MessageStatus.Acknowledged));

        vm.expectRevert(Router.InvalidStatus.selector);
        router.retryMessage(sentMessage, address(adapter2));
    }

    function test_RetryIsPermissionless() public {
        address other = address(0xDEAD);

        vm.expectEmit(true, true, false, true);
        emit MessageRetried(sentMessageId, address(adapter2));

        vm.prank(other);
        router.retryMessage(sentMessage, address(adapter2));

        assertEq(adapter2.callCount(), 1, "Adapter2 should be called once");
        assertEq(uint8(router.statusOf(sentMessageId)), uint8(MessageStatus.Sent), "Status should remain Sent");
    }

    function test_RevertWhen_RetryUnknownMessage() public {
        MessageLib.Message memory unknownMsg = MessageLib.Message({
            srcChainId: LOCAL_CHAIN_ID,
            dstChainId: DST_CHAIN_ID,
            sender: address(this),
            receiver: receiver,
            nonce: 999,
            quorum: 1,
            payload: abi.encode("unknown")
        });

        vm.expectRevert(Router.InvalidStatus.selector);
        router.retryMessage(unknownMsg, address(adapter2));
    }

    function test_RevertWhen_RetryAdapterNotAllowed() public {
        address unallowedAdapter = address(0x999);
        vm.expectRevert(Router.AdapterNotAllowed.selector);
        router.retryMessage(sentMessage, unallowedAdapter);
    }
}
