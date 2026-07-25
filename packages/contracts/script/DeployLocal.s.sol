// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {Script, console} from "forge-std/Script.sol";
import {Router} from "../src/Router.sol";
import {LocalRelayAdapter} from "../test/e2e/LocalRelayAdapter.sol";

contract DeployLocal is Script {
    function run() external returns (address routerAddr, address[] memory adapterAddrs) {
        uint256 deployerPrivateKey =
            vm.envOr("PRIVATE_KEY", uint256(0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80));
        address deployer = vm.addr(deployerPrivateKey);

        uint64 localChainId = uint64(vm.envOr("CHAIN_ID_LOCAL", block.chainid));
        uint256 defaultPeer = localChainId == 31337 ? uint256(31338) : uint256(31337);
        uint256[] memory singlePeer = new uint256[](1);
        singlePeer[0] = vm.envOr("CHAIN_ID_PEER", defaultPeer);
        uint256[] memory peerChainIds = vm.envOr("PEER_CHAIN_IDS", ",", singlePeer);

        address keeper = vm.envOr("KEEPER_ADDRESS", address(0x70997970C51812dc3A010C7d01b50e0d17dc79C8));
        address relayer = vm.envOr("RELAYER_ADDRESS", deployer);
        uint256 numAdapters = vm.envOr("NUM_ADAPTERS", uint256(1));

        // Optional multi-keeper set; falls back to the 1-of-1 seed keeper when unset.
        address[] memory keeperSet = vm.envOr("KEEPER_ADDRESSES", ",", new address[](0));
        uint256 ackThreshold = vm.envOr("ACK_THRESHOLD", uint256(1));
        uint256 minQuorum = vm.envOr("MIN_QUORUM", uint256(1));

        vm.startBroadcast(deployerPrivateKey);

        Router router = new Router(localChainId, deployer, keeper);

        // All chains must run this script on a fresh account with the same deployer so that
        // adapter i lands at the same deterministic address everywhere; each adapter then
        // mirrors its own address as the trusted remote on every peer chain.
        adapterAddrs = new address[](numAdapters);
        for (uint256 i = 0; i < numAdapters; i++) {
            LocalRelayAdapter adapter = new LocalRelayAdapter(address(router), deployer);
            router.setAdapter(address(adapter), true);
            for (uint256 j = 0; j < peerChainIds.length; j++) {
                adapter.setRemote(uint64(peerChainIds[j]), bytes32(uint256(uint160(address(adapter)))));
            }
            adapter.setRelayer(relayer);
            adapterAddrs[i] = address(adapter);
        }

        if (keeperSet.length > 0) {
            router.setKeepers(keeperSet, uint8(ackThreshold));
        }
        if (minQuorum > 1) {
            router.setMinQuorum(uint8(minQuorum));
        }

        vm.stopBroadcast();

        console.log("ROUTER_ADDRESS=%s", address(router));
        for (uint256 i = 0; i < numAdapters; i++) {
            console.log("ADAPTER_ADDRESS_%s=%s", i, adapterAddrs[i]);
        }

        return (address(router), adapterAddrs);
    }
}
