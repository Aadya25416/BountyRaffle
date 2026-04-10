// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {BountyRaffle} from "../src/BountyRaffle.sol";
import {VRFCoordinatorV2Mock} from "./mocks/VRFCoordinatorV2Mock.sol";

contract BountyRaffleTest is Test {
    BountyRaffle internal raffle;
    VRFCoordinatorV2Mock internal vrfCoordinator;

    address internal instructor = makeAddr("instructor");
    address internal treasury = makeAddr("treasury");
    address internal alice = makeAddr("alice");
    address internal bob = makeAddr("bob");

    function setUp() external {
        raffle = new BountyRaffle(instructor, treasury, 500);
        vrfCoordinator = new VRFCoordinatorV2Mock();

        vm.prank(instructor);
        raffle.configureVrf(address(vrfCoordinator), bytes32(0), 1, 1, 500000);

        vm.deal(alice, 10 ether);
        vm.deal(bob, 10 ether);
    }

    function testCreateRoundByInstructor() external {
        vm.prank(instructor);
        uint256 roundId = raffle.createRound("Week 1", 0.1 ether, uint64(block.timestamp + 1 days), 100);

        (string memory name, uint64 closeTimestamp, uint96 entryFee, uint32 maxParticipants,,) =
            raffle.rounds(roundId);

        assertEq(name, "Week 1");
        assertEq(closeTimestamp, block.timestamp + 1 days);
        assertEq(entryFee, 0.1 ether);
        assertEq(maxParticipants, 100);
    }

    function testEnterAndCloseRound() external {
        vm.prank(instructor);
        uint256 roundId = raffle.createRound("Week 1", 0.1 ether, uint64(block.timestamp + 5), 10);

        vm.prank(alice);
        raffle.enterRound{value: 0.1 ether}(roundId);

        vm.prank(bob);
        raffle.enterRound{value: 0.1 ether}(roundId);

        vm.warp(block.timestamp + 6);
        vm.prank(instructor);
        raffle.closeRoundWithPseudoRandom(roundId);

        (, , , , BountyRaffle.RoundStatus status, address winner) = raffle.rounds(roundId);
        assertEq(uint256(status), uint256(BountyRaffle.RoundStatus.Finalized));
        assertTrue(winner == alice || winner == bob);
    }

    function testFullLifecycleWithVerifications() external {

    //Create round and verify round status

    vm.prank(instructor);
    uint256 roundId = raffle.createRound("Test Round", 0.1 ether, uint64(block.timestamp + 1 days), 5);
    (, , , , BountyRaffle.RoundStatus status,) = raffle.rounds(roundId);
    assertEq(uint256(status), uint256(BountyRaffle.RoundStatus.Open));

    // verify entry by paying a fix amt
    uint256 initialContractBalance = address(raffle).balance;
    vm.prank(alice);
    raffle.enterRound{value: 0.1 ether}(roundId);
    vm.prank(bob);
    raffle.enterRound{value: 0.1 ether}(roundId);
    assertEq(raffle.getParticipantCount(roundId), 2);
    assertEq(address(raffle).balance, initialContractBalance + 0.2 ether);  // Contract received fees

    // round is closed with random winner
    vm.warp(block.timestamp + 1 days + 1);
    uint256 aliceBalanceBefore = alice.balance;
    uint256 bobBalanceBefore = bob.balance;
    uint256 accruedFeesBefore = raffle.accruedInstructorFees();
    vm.prank(instructor);
    raffle.closeRoundWithPseudoRandom(roundId);

    // winner can be alice or bob
    address winner;
    (,,,, status, winner) = raffle.rounds(roundId);
    assertEq(uint256(status), uint256(BountyRaffle.RoundStatus.Finalized));
    assertTrue(winner == alice || winner == bob);

    //winner gets the pool minus money received by instructor
    uint256 expectedPool = 0.2 ether;
    uint256 expectedFee = (expectedPool * 500) / 10_000;  // 5% instructor fee
    uint256 expectedWinnerPayout = expectedPool - expectedFee;
    if (winner == alice) {
        assertEq(alice.balance, aliceBalanceBefore + expectedWinnerPayout);
        assertEq(bob.balance, bobBalanceBefore);  // Loser unchanged
    } else {
        assertEq(bob.balance, bobBalanceBefore + expectedWinnerPayout);
        assertEq(alice.balance, aliceBalanceBefore);
    }
    assertEq(raffle.accruedInstructorFees(), accruedFeesBefore + expectedFee);
    assertEq(address(raffle).balance, initialContractBalance + 0.2 ether - expectedWinnerPayout);  // Contract balance after payout

    //round cannot be entered after closing
    address lateParticipant = makeAddr("lateParticipant");
    vm.deal(lateParticipant, 1 ether);
    vm.expectRevert(BountyRaffle.RoundNotOpen.selector);
    vm.prank(lateParticipant);
    raffle.enterRound{value: 0.1 ether}(roundId);
    }

    function testUnhappyPaths() external {
    // Create round
    vm.prank(instructor);
    uint256 roundId = raffle.createRound("Unhappy Round", 0.1 ether, uint64(block.timestamp + 1 days), 2);

    // Enter valid participants
    vm.prank(alice);
    raffle.enterRound{value: 0.1 ether}(roundId);
    vm.prank(bob);
    raffle.enterRound{value: 0.1 ether}(roundId);

    // entering after max participation reach
    address extra = makeAddr("extra");
    vm.deal(extra, 1 ether);
    vm.expectRevert(BountyRaffle.MaxParticipantsReached.selector);
    vm.prank(extra);
    raffle.enterRound{value: 0.1 ether}(roundId);

    // insufficient fee
    vm.expectRevert(BountyRaffle.IncorrectEntryFee.selector);
    vm.prank(extra);
    raffle.enterRound{value: 0.05 ether}(roundId);

    // enter after closing
    vm.warp(block.timestamp + 1 days + 1);
    vm.expectRevert(BountyRaffle.RoundNotClosable.selector);  // enterRound checks this indirectly via status
    vm.prank(extra);
    raffle.enterRound{value: 0.1 ether}(roundId);

    // trying to close round beforetime
    vm.warp(block.timestamp - 2);  // Reset time
    vm.expectRevert(BountyRaffle.RoundNotClosable.selector);
    vm.prank(instructor);
    raffle.closeRoundWithPseudoRandom(roundId);
    }

    function testVrfWinnerSelection() external {
        vm.prank(instructor);
        uint256 roundId = raffle.createRound("VRF Round", 1 ether, uint64(block.timestamp + 10), 5);

        vm.prank(alice);
        raffle.enterRound{value: 1 ether}(roundId);
        vm.prank(bob);
        raffle.enterRound{value: 1 ether}(roundId);

        vm.warp(block.timestamp + 11);

        uint256 requestId = raffle.requestRandomWinner(roundId);
        assertEq(raffle.vrfRequestToRoundId(requestId), roundId);

        (, , , , BountyRaffle.RoundStatus status, ) = raffle.rounds(roundId);
        assertEq(uint256(status), uint256(BountyRaffle.RoundStatus.Closed));

        uint256[] memory randomWords = new uint256[](1);
        randomWords[0] = 0; // Alice wins

        vm.prank(address(vrfCoordinator));
        raffle.fulfillRandomWords(requestId, randomWords);

        address winner;
        (, , , , status, winner) = raffle.rounds(roundId);
        assertEq(uint256(status), uint256(BountyRaffle.RoundStatus.Finalized));
        assertEq(winner, alice);
    }

    function testOnlyCoordinatorCanFulfill() external {
        vm.prank(instructor);
        uint256 roundId = raffle.createRound("VRF Round", 1 ether, uint64(block.timestamp + 10), 5);

        vm.prank(alice);
        raffle.enterRound{value: 1 ether}(roundId);

        vm.warp(block.timestamp + 11);
        uint256 requestId = raffle.requestRandomWinner(roundId);

        uint256[] memory randomWords = new uint256[](1);
        vm.expectRevert(BountyRaffle.OnlyCoordinator.selector);
        raffle.fulfillRandomWords(requestId, randomWords);
    }

    function testCannotFulfillTwice() external {
        vm.prank(instructor);
        uint256 roundId = raffle.createRound("VRF Round", 1 ether, uint64(block.timestamp + 10), 5);

        vm.prank(alice);
        raffle.enterRound{value: 1 ether}(roundId);

        vm.warp(block.timestamp + 11);
        uint256 requestId = raffle.requestRandomWinner(roundId);

        uint256[] memory randomWords = new uint256[](1);
        vm.prank(address(vrfCoordinator));
        raffle.fulfillRandomWords(requestId, randomWords);

        vm.expectRevert(BountyRaffle.InvalidRoundStatus.selector);
        vm.prank(address(vrfCoordinator));
        raffle.fulfillRandomWords(requestId, randomWords);
    }

    // TODO (Issue #5/#6/#7/#10): expand lifecycle, automation, pagination, and invariant tests.
}
