// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {Test} from "forge-std/Test.sol";
import {Router} from "../../src/Router.sol";
import {CCIPAdapter} from "../../src/adapters/CCIPAdapter.sol";
import {MessageLib} from "../../src/libraries/MessageLib.sol";

/// @title CCIPAdapterForkTest
/// @notice Fork tests against live Chainlink CCIP Router on Ethereum Mainnet.
/// @dev Proves interface ABI compatibility with deployed CCIP Router bytecode.
/// How to run:
/// set -a; . ../../.env; set +a; forge test --match-path 'test/fork/*' -vv
contract CCIPAdapterForkTest is Test {
    Router public router;
    CCIPAdapter public adapter;

    uint64 public constant LOCAL_CHAIN_ID = 1;
    uint64 public constant DST_CHAIN_ID = 8453;
    uint64 public constant BASE_CCIP_SELECTOR = 15971525489660198786;
    address public constant MAINNET_CCIP_ROUTER = 0x80226fc0Ee2b096224EeAc085Bb9a8cba1146f7D;

    address public owner = address(0x10);
    address public keeper = address(0x20);
    bytes32 public remoteAdapter = bytes32(uint256(uint160(address(0x8888))));

    bytes public sampleEncodedMessage;

    function setUp() public {
        string memory rpc = vm.envOr("MAINNET_RPC", string(""));
        if (bytes(rpc).length == 0) {
            vm.skip(true);
            return;
        }

        vm.createSelectFork(vm.rpcUrl("mainnet"));

        router = new Router(LOCAL_CHAIN_ID, owner, keeper);
        adapter = new CCIPAdapter(address(router), MAINNET_CCIP_ROUTER, owner);

        vm.startPrank(owner);
        router.setAdapter(address(adapter), true);
        adapter.setLane(DST_CHAIN_ID, BASE_CCIP_SELECTOR);
        adapter.setRemote(DST_CHAIN_ID, remoteAdapter);
        vm.stopPrank();

        MessageLib.Message memory msgObj = MessageLib.Message({
            srcChainId: LOCAL_CHAIN_ID,
            dstChainId: DST_CHAIN_ID,
            sender: address(0x1111),
            receiver: address(0x2222),
            nonce: 1,
            quorum: 1,
            payload: bytes("hello")
        });
        sampleEncodedMessage = MessageLib.encode(msgObj);
    }

    function test_ForkEstimateFee_ReturnsNonZero() public {
        uint256 fee = adapter.estimateFee(DST_CHAIN_ID, sampleEncodedMessage);
        assertGt(fee, 0);
    }

    function test_ForkSend_AcceptsOurMessage() public {
        uint256 fee = adapter.estimateFee(DST_CHAIN_ID, sampleEncodedMessage);
        vm.deal(address(router), fee);
        vm.prank(address(router));
        adapter.sendMessage{value: fee}(DST_CHAIN_ID, sampleEncodedMessage);
    }
}
