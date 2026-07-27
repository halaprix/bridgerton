// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {Script, console} from "forge-std/Script.sol";
import {Router} from "../src/Router.sol";
import {LocalRelayAdapter} from "../test/e2e/LocalRelayAdapter.sol";

contract Deploy is Script {
    struct DeployConfig {
        uint256 deployerPrivateKey;
        address deployer;
        uint64 localChainId;
        uint256[] peerChainIds;
        address keeper;
        uint256 numAdapters;
        address[] relayers;
        address[] keeperSet;
        uint256 ackThreshold;
        uint256 minQuorum;
        bool unsafeSingleOperator;
    }

    function _readConfig() internal view returns (DeployConfig memory cfg) {
        cfg.deployerPrivateKey =
            vm.envOr("PRIVATE_KEY", uint256(0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80));
        cfg.deployer = vm.addr(cfg.deployerPrivateKey);

        cfg.localChainId = uint64(vm.envOr("CHAIN_ID_LOCAL", block.chainid));
        uint256[] memory singlePeer = new uint256[](1);
        singlePeer[0] =
            vm.envOr("CHAIN_ID_PEER", cfg.localChainId == 31337 ? uint256(31338) : uint256(31337));
        cfg.peerChainIds = vm.envOr("PEER_CHAIN_IDS", ",", singlePeer);

        cfg.keeper = vm.envOr("KEEPER_ADDRESS", address(0x70997970C51812dc3A010C7d01b50e0d17dc79C8));
        cfg.numAdapters = vm.envOr("NUM_ADAPTERS", uint256(1));

        // One relayer per adapter (adapter i gets relayers[i % len]); falls back to a single
        // RELAYER_ADDRESS (or the deployer) for every adapter.
        address[] memory singleRelayer = new address[](1);
        singleRelayer[0] = vm.envOr("RELAYER_ADDRESS", cfg.deployer);
        cfg.relayers = vm.envOr("RELAYER_ADDRESSES", ",", singleRelayer);

        // Optional multi-keeper set; falls back to the 1-of-1 seed keeper when unset.
        cfg.keeperSet = vm.envOr("KEEPER_ADDRESSES", ",", new address[](0));
        cfg.ackThreshold = vm.envOr("ACK_THRESHOLD", uint256(1));
        cfg.minQuorum = vm.envOr("MIN_QUORUM", uint256(1));
        cfg.unsafeSingleOperator = vm.envOr("UNSAFE_SINGLE_OPERATOR", false);
    }

    /// @dev Validates production profile constraints: minQuorum >= 2, keeper set >= 2, ackThreshold >= 2.
    /// Only enforced if UNSAFE_SINGLE_OPERATOR is not explicitly set to true.
    /// This check prevents accidental single-operator deployments that bypass security assumptions.
    function _checkProductionProfile(
        uint256 minQuorum,
        address[] memory keeperSet,
        uint256 ackThreshold,
        bool unsafeSingleOperator
    ) public pure {
        if (unsafeSingleOperator) {
            return;
        }

        if (minQuorum < 2) {
            revert(
                "BRI-M02: Production deployment requires minQuorum >= 2. Either set MIN_QUORUM >= 2 or explicitly opt out with UNSAFE_SINGLE_OPERATOR=true"
            );
        }

        if (keeperSet.length < 2) {
            revert(
                "BRI-M02: Production deployment requires keeper set length >= 2. Either set KEEPER_ADDRESSES with 2+ keepers or explicitly opt out with UNSAFE_SINGLE_OPERATOR=true"
            );
        }

        if (ackThreshold < 2) {
            revert(
                "BRI-M02: Production deployment requires ackThreshold >= 2. Either set ACK_THRESHOLD >= 2 or explicitly opt out with UNSAFE_SINGLE_OPERATOR=true"
            );
        }
    }

    function run() external returns (address routerAddr, address[] memory adapterAddrs) {
        DeployConfig memory cfg = _readConfig();

        _checkProductionProfile(cfg.minQuorum, cfg.keeperSet, cfg.ackThreshold, cfg.unsafeSingleOperator);

        vm.startBroadcast(cfg.deployerPrivateKey);

        Router router = new Router(cfg.localChainId, cfg.deployer, cfg.keeper);

        // All chains must run this script on a fresh account with the same deployer so that
        // adapter i lands at the same deterministic address everywhere; each adapter then
        // mirrors its own address as the trusted remote on every peer chain.
        adapterAddrs = new address[](cfg.numAdapters);
        for (uint256 i = 0; i < cfg.numAdapters; i++) {
            LocalRelayAdapter adapter = new LocalRelayAdapter(address(router), cfg.deployer);
            router.setAdapter(address(adapter), true);
            for (uint256 j = 0; j < cfg.peerChainIds.length; j++) {
                adapter.setRemote(uint64(cfg.peerChainIds[j]), bytes32(uint256(uint160(address(adapter)))));
            }
            adapter.setRelayer(cfg.relayers[i % cfg.relayers.length]);
            adapterAddrs[i] = address(adapter);
        }

        if (cfg.keeperSet.length > 0) {
            router.setKeepers(cfg.keeperSet, uint8(cfg.ackThreshold));
        }
        if (cfg.minQuorum > 1) {
            router.setMinQuorum(uint8(cfg.minQuorum));
        }

        vm.stopBroadcast();

        console.log("ROUTER_ADDRESS=%s", address(router));
        for (uint256 i = 0; i < cfg.numAdapters; i++) {
            console.log("ADAPTER_ADDRESS_%s=%s", i, adapterAddrs[i]);
        }

        return (address(router), adapterAddrs);
    }
}
