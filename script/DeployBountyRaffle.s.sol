// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Script} from "forge-std/Script.sol";
import {BountyRaffle} from "../src/BountyRaffle.sol";

contract DeployBountyRaffle is Script {
    function run() external returns (BountyRaffle deployed) {
        uint256 privateKey = vm.envUint("PRIVATE_KEY");
        address instructor = vm.envAddress("INSTRUCTOR");
        address treasury = vm.envAddress("TREASURY");
        uint16 feeBps = uint16(vm.envUint("FEE_BPS"));

        vm.startBroadcast(privateKey);
        deployed = new BountyRaffle(instructor, treasury, feeBps);
        vm.stopBroadcast();
    }
}