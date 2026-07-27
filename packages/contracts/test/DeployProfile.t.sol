// SPDX-License-Identifier: MIT
pragma solidity ^0.8.33;

import {Test} from "forge-std/Test.sol";
import {Deploy} from "../script/Deploy.s.sol";

contract DeployProfileTest is Test {
    Deploy deployScript;

    function setUp() public {
        deployScript = new Deploy();
    }

    /// @dev Test: should revert on 1-of-1 without UNSAFE_SINGLE_OPERATOR flag (minQuorum violation).
    function test_RevertOnSingleOperatorWithoutFlag() public {
        address[] memory singleKeeper = new address[](1);
        singleKeeper[0] = address(0x1234);

        // Checks minQuorum first, which is 1 in this case
        vm.expectRevert(
            abi.encodeWithSignature(
                "Error(string)",
                "BRI-M02: Production deployment requires minQuorum >= 2. Either set MIN_QUORUM >= 2 or explicitly opt out with UNSAFE_SINGLE_OPERATOR=true"
            )
        );
        deployScript._checkProductionProfile(1, singleKeeper, 1, false);
    }

    /// @dev Test: should revert on single keeper with minQuorum >= 2.
    function test_RevertOnSingleKeeperWithMinQuorum() public {
        address[] memory singleKeeper = new address[](1);
        singleKeeper[0] = address(0x1234);

        vm.expectRevert(
            abi.encodeWithSignature(
                "Error(string)",
                "BRI-M02: Production deployment requires keeper set length >= 2. Either set KEEPER_ADDRESSES with 2+ keepers or explicitly opt out with UNSAFE_SINGLE_OPERATOR=true"
            )
        );
        deployScript._checkProductionProfile(2, singleKeeper, 2, false);
    }

    /// @dev Test: should pass with UNSAFE_SINGLE_OPERATOR flag set to true.
    function test_PassWithUnsafeSingleOperatorFlag() public {
        address[] memory singleKeeper = new address[](1);
        singleKeeper[0] = address(0x1234);

        // Should not revert
        deployScript._checkProductionProfile(1, singleKeeper, 1, true);
    }

    /// @dev Test: should pass with minQuorum >= 2, keeper set >= 2, ackThreshold >= 2.
    function test_PassWithHardenedProfile() public {
        address[] memory keeperSet = new address[](2);
        keeperSet[0] = address(0x1234);
        keeperSet[1] = address(0x5678);

        // Should not revert
        deployScript._checkProductionProfile(2, keeperSet, 2, false);
    }

    /// @dev Test: should revert if minQuorum < 2 without flag.
    function test_RevertOnMinQuorumLessThanTwo() public {
        address[] memory keeperSet = new address[](2);
        keeperSet[0] = address(0x1234);
        keeperSet[1] = address(0x5678);

        vm.expectRevert(
            abi.encodeWithSignature(
                "Error(string)",
                "BRI-M02: Production deployment requires minQuorum >= 2. Either set MIN_QUORUM >= 2 or explicitly opt out with UNSAFE_SINGLE_OPERATOR=true"
            )
        );
        deployScript._checkProductionProfile(1, keeperSet, 2, false);
    }

    /// @dev Test: should revert if ackThreshold < 2 without flag.
    function test_RevertOnAckThresholdLessThanTwo() public {
        address[] memory keeperSet = new address[](2);
        keeperSet[0] = address(0x1234);
        keeperSet[1] = address(0x5678);

        vm.expectRevert(
            abi.encodeWithSignature(
                "Error(string)",
                "BRI-M02: Production deployment requires ackThreshold >= 2. Either set ACK_THRESHOLD >= 2 or explicitly opt out with UNSAFE_SINGLE_OPERATOR=true"
            )
        );
        deployScript._checkProductionProfile(2, keeperSet, 1, false);
    }

    /// @dev Test: should pass with 2-of-3 keeper set and minQuorum 2.
    function test_PassWith2Of3Keepers() public {
        address[] memory keeperSet = new address[](3);
        keeperSet[0] = address(0x1111);
        keeperSet[1] = address(0x2222);
        keeperSet[2] = address(0x3333);

        // Should not revert
        deployScript._checkProductionProfile(2, keeperSet, 2, false);
    }

    /// @dev Test: should pass with high quorum values.
    function test_PassWithHighQuorum() public {
        address[] memory keeperSet = new address[](5);
        keeperSet[0] = address(0x1111);
        keeperSet[1] = address(0x2222);
        keeperSet[2] = address(0x3333);
        keeperSet[3] = address(0x4444);
        keeperSet[4] = address(0x5555);

        // Should not revert
        deployScript._checkProductionProfile(4, keeperSet, 3, false);
    }
}
