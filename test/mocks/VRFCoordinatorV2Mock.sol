// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {IVRFCoordinatorV2Like} from "../../src/interfaces/IVRFCoordinatorV2Like.sol";

contract VRFCoordinatorV2Mock is IVRFCoordinatorV2Like {
    uint256 public nextRequestId = 1;

    function requestRandomWords(
        bytes32,
        uint64,
        uint16,
        uint32,
        uint32
    ) external override returns (uint256 requestId) {
        requestId = nextRequestId++;
    }

    function fulfill(address consumer, uint256 requestId, uint256[] memory randomWords) external {
        (bool ok,) = consumer.call(
            abi.encodeWithSignature("fulfillRandomWords(uint256,uint256[])", requestId, randomWords)
        );
        require(ok, "Fulfillment failed");
    }
}
