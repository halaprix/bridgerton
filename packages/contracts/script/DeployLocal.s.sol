// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {Script, console} from "forge-std/Script.sol";
import {Router} from "../src/Router.sol";
import {LocalRelayAdapter} from "../test/e2e/LocalRelayAdapter.sol";

contract DeployLocal is Script {
    function run() external returns (address routerAddr, address adapterAddr) {
        uint256 deployerPrivateKey = vm.envOr(
            "PRIVATE_KEY",
            uint256(0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80)
        );
        address deployer = vm.addr(deployerPrivateKey);

        uint64 localChainId = uint64(vm.envOr("CHAIN_ID_LOCAL", block.chainid));
        uint64 peerChainId = uint64(vm.envOr("CHAIN_ID_PEER", localChainId == 31337 ? uint256(31338) : uint256(31337)));

        address keeper = vm.envOr("KEEPER_ADDRESS", address(0x70997970C51812dc3A010C7d01b50e0d17dc79C8));
        address relayer = vm.envOr("RELAYER_ADDRESS", deployer);

        // Deterministic adapter address on fresh anvil when deployed second
        address peerAdapter = vm.envOr("PEER_ADAPTER", address(0xe7f1725E7734CE288F8367e1Bb143E90bb3F0512));

        vm.startBroadcast(deployerPrivateKey);

        Router router = new Router(localChainId, deployer, keeper);
        LocalRelayAdapter adapter = new LocalRelayAdapter(address(router), deployer);

        router.setAdapter(address(adapter), true);
        adapter.setRemote(peerChainId, bytes32(uint256(uint160(peerAdapter))));
        adapter.setRelayer(relayer);

        vm.stopBroadcast();

        console.log("ROUTER_ADDRESS=%s", address(router));
        console.log("ADAPTER_ADDRESS=%s", address(adapter));

        return (address(router), address(adapter));
    }
}
