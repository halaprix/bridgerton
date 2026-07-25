// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {Test} from "forge-std/Test.sol";
import {Router} from "../src/Router.sol";
import {MockAdapter} from "./mocks/MockAdapter.sol";
import {MessageLib, MessageStatus} from "../src/libraries/MessageLib.sol";
import {ECDSA} from "solady/utils/ECDSA.sol";
import {Ownable} from "solady/auth/Ownable.sol";

contract RouterAckMultiSigTest is Test {
    Router public router;
    MockAdapter public adapter;

    uint64 public constant LOCAL_CHAIN_ID = 1;
    uint64 public constant DST_CHAIN_ID = 10;

    address public owner = address(0x10);
    address public receiver = address(0x30);

    uint256[3] public keeperPks = [uint256(0xA11CE), uint256(0xB0B), uint256(0xCA401)];
    address[] public keeperSet;

    bytes32 public sentMessageId;

    event KeepersSet(address[] keepers, uint8 ackThreshold);
    event MessageAcknowledged(bytes32 indexed messageId, bool success);

    function setUp() public {
        vm.prank(owner);
        router = new Router(LOCAL_CHAIN_ID, owner, vm.addr(keeperPks[0]));
        adapter = new MockAdapter();
        vm.prank(owner);
        router.setAdapter(address(adapter), true);

        keeperSet = new address[](3);
        for (uint256 i = 0; i < 3; i++) {
            keeperSet[i] = vm.addr(keeperPks[i]);
        }
        vm.prank(owner);
        router.setKeepers(keeperSet, 2);

        sentMessageId = router.sendMessage(DST_CHAIN_ID, receiver, abi.encode("multisig"), address(adapter));
    }

    function _receipt() internal view returns (MessageLib.Receipt memory) {
        return MessageLib.Receipt({
            messageId: sentMessageId, dstChainId: DST_CHAIN_ID, success: true, returnDataHash: keccak256("retData")
        });
    }

    function _sign(uint256 pk, MessageLib.Receipt memory r) internal pure returns (bytes memory) {
        bytes32 digest = ECDSA.toEthSignedMessageHash(MessageLib.receiptDigest(r));
        (uint8 v, bytes32 rSig, bytes32 sSig) = vm.sign(pk, digest);
        return abi.encodePacked(rSig, sSig, v);
    }

    /// @dev Signs with the given keeper pks and returns signatures sorted by ascending signer address.
    function _sortedSigs(uint256[] memory pks, MessageLib.Receipt memory r) internal pure returns (bytes[] memory) {
        address[] memory signers = new address[](pks.length);
        for (uint256 i = 0; i < pks.length; i++) {
            signers[i] = vm.addr(pks[i]);
        }
        // Insertion sort pks by signer address.
        for (uint256 i = 1; i < pks.length; i++) {
            uint256 pk = pks[i];
            address signer = signers[i];
            uint256 j = i;
            while (j > 0 && signers[j - 1] > signer) {
                signers[j] = signers[j - 1];
                pks[j] = pks[j - 1];
                j--;
            }
            signers[j] = signer;
            pks[j] = pk;
        }
        bytes[] memory sigs = new bytes[](pks.length);
        for (uint256 i = 0; i < pks.length; i++) {
            sigs[i] = _sign(pks[i], r);
        }
        return sigs;
    }

    function _pks2(uint256 a, uint256 b) internal pure returns (uint256[] memory pks) {
        pks = new uint256[](2);
        pks[0] = a;
        pks[1] = b;
    }

    // ---------------------------------------------------------------
    // setKeepers administration
    // ---------------------------------------------------------------

    function test_ConstructorSeedsOneOfOne() public {
        vm.prank(owner);
        Router fresh = new Router(LOCAL_CHAIN_ID, owner, vm.addr(keeperPks[0]));
        assertEq(fresh.ackThreshold(), 1, "fresh router should be 1-of-1");
        assertEq(fresh.getKeepers().length, 1, "fresh router should have one keeper");
        assertTrue(fresh.isKeeper(vm.addr(keeperPks[0])), "seed keeper missing");
    }

    function test_SetKeepers_ReplacesSetAndEmits() public {
        address[] memory newSet = new address[](2);
        newSet[0] = address(0x111);
        newSet[1] = address(0x222);

        vm.expectEmit(true, true, true, true);
        emit KeepersSet(newSet, 2);

        vm.prank(owner);
        router.setKeepers(newSet, 2);

        assertEq(router.ackThreshold(), 2, "threshold mismatch");
        assertEq(router.getKeepers().length, 2, "keeper list length mismatch");
        assertTrue(router.isKeeper(address(0x111)) && router.isKeeper(address(0x222)), "new keepers missing");
        for (uint256 i = 0; i < 3; i++) {
            assertFalse(router.isKeeper(keeperSet[i]), "old keeper membership must be revoked");
        }
    }

    function test_RevertWhen_SetKeepers_InvalidArgs() public {
        vm.startPrank(owner);

        address[] memory empty = new address[](0);
        vm.expectRevert(Router.InvalidKeeperSet.selector);
        router.setKeepers(empty, 1);

        address[] memory withZero = new address[](2);
        withZero[0] = address(0x111);
        withZero[1] = address(0);
        vm.expectRevert(Router.InvalidKeeperSet.selector);
        router.setKeepers(withZero, 1);

        address[] memory withDup = new address[](2);
        withDup[0] = address(0x111);
        withDup[1] = address(0x111);
        vm.expectRevert(Router.InvalidKeeperSet.selector);
        router.setKeepers(withDup, 1);

        address[] memory ok = new address[](2);
        ok[0] = address(0x111);
        ok[1] = address(0x222);
        vm.expectRevert(Router.InvalidKeeperSet.selector);
        router.setKeepers(ok, 0);
        vm.expectRevert(Router.InvalidKeeperSet.selector);
        router.setKeepers(ok, 3);

        vm.stopPrank();
    }

    function test_OnlyOwnerSetsKeepers() public {
        address[] memory newSet = new address[](1);
        newSet[0] = address(0x111);
        vm.prank(address(0xdead));
        vm.expectRevert(Ownable.Unauthorized.selector);
        router.setKeepers(newSet, 1);
    }

    // ---------------------------------------------------------------
    // M-of-N acknowledge
    // ---------------------------------------------------------------

    function test_Acknowledge_TwoOfThree() public {
        MessageLib.Receipt memory r = _receipt();
        bytes[] memory sigs = _sortedSigs(_pks2(keeperPks[0], keeperPks[1]), r);

        vm.expectEmit(true, true, true, true);
        emit MessageAcknowledged(sentMessageId, true);

        router.acknowledge(r, sigs);

        assertEq(uint8(router.statusOf(sentMessageId)), uint8(MessageStatus.Acknowledged));
        MessageLib.Receipt memory stored = router.receiptOf(sentMessageId);
        assertEq(stored.returnDataHash, keccak256("retData"));
    }

    function test_Acknowledge_AnyTwoKeepersSuffice() public {
        MessageLib.Receipt memory r = _receipt();
        bytes[] memory sigs = _sortedSigs(_pks2(keeperPks[1], keeperPks[2]), r);

        router.acknowledge(r, sigs);
        assertEq(uint8(router.statusOf(sentMessageId)), uint8(MessageStatus.Acknowledged));
    }

    function test_RevertWhen_SignaturesOutOfOrder() public {
        MessageLib.Receipt memory r = _receipt();
        bytes[] memory sigs = _sortedSigs(_pks2(keeperPks[0], keeperPks[1]), r);
        (sigs[0], sigs[1]) = (sigs[1], sigs[0]);

        vm.expectRevert(Router.InvalidMultiSigKeeper.selector);
        router.acknowledge(r, sigs);
    }

    function test_RevertWhen_DuplicateSigner() public {
        MessageLib.Receipt memory r = _receipt();
        bytes[] memory sigs = new bytes[](2);
        sigs[0] = _sign(keeperPks[0], r);
        sigs[1] = _sign(keeperPks[0], r);

        vm.expectRevert(Router.InvalidMultiSigKeeper.selector);
        router.acknowledge(r, sigs);
    }

    function test_RevertWhen_NonKeeperSigner() public {
        MessageLib.Receipt memory r = _receipt();
        bytes[] memory sigs = _sortedSigs(_pks2(keeperPks[0], uint256(0xBAD)), r);

        vm.expectRevert(Router.InvalidMultiSigKeeper.selector);
        router.acknowledge(r, sigs);
    }

    function test_RevertWhen_WrongSignatureCount() public {
        MessageLib.Receipt memory r = _receipt();

        bytes[] memory one = new bytes[](1);
        one[0] = _sign(keeperPks[0], r);
        vm.expectRevert(Router.InvalidSignatureCount.selector);
        router.acknowledge(r, one);

        uint256[] memory all = new uint256[](3);
        (all[0], all[1], all[2]) = (keeperPks[0], keeperPks[1], keeperPks[2]);
        bytes[] memory three = _sortedSigs(all, r);
        vm.expectRevert(Router.InvalidSignatureCount.selector);
        router.acknowledge(r, three);
    }

    function test_RevertWhen_OldKeeperSignsAfterRotation() public {
        address[] memory newSet = new address[](1);
        newSet[0] = vm.addr(uint256(0xDEED));
        vm.prank(owner);
        router.setKeepers(newSet, 1);

        MessageLib.Receipt memory r = _receipt();
        bytes[] memory sigs = new bytes[](1);
        sigs[0] = _sign(keeperPks[0], r);

        vm.expectRevert(Router.InvalidMultiSigKeeper.selector);
        router.acknowledge(r, sigs);
    }
}
