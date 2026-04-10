// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {IAutomationCompatible} from "./interfaces/IAutomationCompatible.sol";
import {IVRFCoordinatorV2Like} from "./interfaces/IVRFCoordinatorV2Like.sol";

contract BountyRaffle is IAutomationCompatible {
    enum RoundStatus {
        Open,
        Closed,
        Finalized
    }

    struct Round {
        string name;
        uint64 closeTimestamp;
        uint96 entryFee;
        uint32 maxParticipants;
        RoundStatus status;
        address winner;
    }

    uint16 public constant MAX_FEE_BPS = 2_000;

    address public immutable instructor;
    address public treasury;
    uint16 public instructorFeeBps;

    uint256 public nextRoundId;
    uint256 public accruedInstructorFees;

    mapping(uint256 => Round) public rounds;
    mapping(uint256 => address[]) internal participants;
    mapping(address => uint256) public winCount;

    IVRFCoordinatorV2Like public vrfCoordinator;
    bytes32 public keyHash;
    uint64 public subscriptionId;
    uint16 public requestConfirmations;
    uint32 public callbackGasLimit;
    mapping(uint256 => uint256) public vrfRequestToRoundId;

    error OnlyInstructor();
    error InvalidFeeBps();
    error InvalidAddress();
    error InvalidRound();
    error RoundNotOpen();
    error RoundNotClosable();
    error MaxParticipantsReached();
    error IncorrectEntryFee();
    error NoParticipants();
    error OnlyCoordinator();
    error InvalidRoundStatus();
    error NotImplemented();

    event RoundCreated(uint256 indexed roundId, string name, uint256 entryFee, uint256 closeTimestamp);
    event EnteredRound(uint256 indexed roundId, address indexed participant);
    event RoundClosed(uint256 indexed roundId);
    event WinnerFinalized(uint256 indexed roundId, address indexed winner, uint256 winnerPayout, uint256 fee);
    event TreasuryUpdated(address indexed oldTreasury, address indexed newTreasury);
    event FeeBpsUpdated(uint16 oldFeeBps, uint16 newFeeBps);
    event InstructorFeesClaimed(address indexed treasury, uint256 amount);
    event VrfWinnerRequested(uint256 indexed roundId, uint256 indexed requestId);

    modifier onlyInstructor() {
        if (msg.sender != instructor) revert OnlyInstructor();
        _;
    }

    constructor(address _instructor, address _treasury, uint16 _instructorFeeBps) {
        if (_instructor == address(0) || _treasury == address(0)) revert InvalidAddress();
        if (_instructorFeeBps > MAX_FEE_BPS) revert InvalidFeeBps();

        instructor = _instructor;
        treasury = _treasury;
        instructorFeeBps = _instructorFeeBps;
    }

    function createRound(string calldata name, uint96 entryFee, uint64 closeTimestamp, uint32 maxParticipants)
        external
        onlyInstructor
        returns (uint256 roundId)
    {
        if (closeTimestamp <= block.timestamp || maxParticipants == 0) revert InvalidRound();

        roundId = nextRoundId++;
        rounds[roundId] = Round({
            name: name,
            closeTimestamp: closeTimestamp,
            entryFee: entryFee,
            maxParticipants: maxParticipants,
            status: RoundStatus.Open,
            winner: address(0)
        });

        emit RoundCreated(roundId, name, entryFee, closeTimestamp);
    }

    function enterRound(uint256 roundId) external payable {
        Round storage round = rounds[roundId];
        if (round.closeTimestamp == 0) revert InvalidRound();
        if (round.status != RoundStatus.Open) revert RoundNotOpen();
        if (block.timestamp >= round.closeTimestamp) revert RoundNotClosable();
        if (msg.value != round.entryFee) revert IncorrectEntryFee();

        address[] storage entries = participants[roundId];
        if (entries.length >= round.maxParticipants) revert MaxParticipantsReached();

        entries.push(msg.sender);
        emit EnteredRound(roundId, msg.sender);
    }

    /**
     * @dev Restricted to local testing or fallback by instructor.
     */
    function closeRoundWithPseudoRandom(uint256 roundId) public onlyInstructor {
        Round storage round = rounds[roundId];
        _assertClosableRound(roundId, round);

        round.status = RoundStatus.Closed;
        emit RoundClosed(roundId);

        uint256 winnerIndex = _drawPseudoRandomWinner(roundId, participants[roundId].length);
        _finalizeRound(roundId, winnerIndex);
    }

    function setTreasury(address newTreasury) external {
        treasury = newTreasury;
    }

    function setInstructorFeeBps(uint16 newFeeBps) external onlyInstructor {
        if (newFeeBps > MAX_FEE_BPS) revert InvalidFeeBps();
        uint16 oldFee = instructorFeeBps;
        instructorFeeBps = newFeeBps;
        emit FeeBpsUpdated(oldFee, newFeeBps);
    }

    // TODO (Issue #4): complete this flow with CEI and robust tests.
    function claimInstructorFees() external {
        revert NotImplemented();
    }

    function configureVrf(
        address coordinator,
        bytes32 _keyHash,
        uint64 _subscriptionId,
        uint16 _requestConfirmations,
        uint32 _callbackGasLimit
    ) external onlyInstructor {
        if (coordinator == address(0)) revert InvalidAddress();
        vrfCoordinator = IVRFCoordinatorV2Like(coordinator);
        keyHash = _keyHash;
        subscriptionId = _subscriptionId;
        requestConfirmations = _requestConfirmations;
        callbackGasLimit = _callbackGasLimit;
    }

    function requestRandomWinner(uint256 roundId) public returns (uint256 requestId) {
        Round storage round = rounds[roundId];
        _assertClosableRound(roundId, round);

        requestId = vrfCoordinator.requestRandomWords(
            keyHash,
            subscriptionId,
            requestConfirmations,
            callbackGasLimit,
            1
        );

        vrfRequestToRoundId[requestId] = roundId;
        round.status = RoundStatus.Closed;

        emit VrfWinnerRequested(roundId, requestId);
        emit RoundClosed(roundId);
    }

    function fulfillRandomWords(uint256 requestId, uint256[] calldata randomWords) external {
        if (msg.sender != address(vrfCoordinator)) revert OnlyCoordinator();

        uint256 roundId = vrfRequestToRoundId[requestId];
        Round storage round = rounds[roundId];

        if (round.status != RoundStatus.Closed) revert InvalidRoundStatus();

        uint256 participantCount = participants[roundId].length;
        if (participantCount == 0) revert NoParticipants();

        uint256 winnerIndex = randomWords[0] % participantCount;
        _finalizeRound(roundId, winnerIndex);
    }

    // TODO (Issue #6): improve scan strategy and performData encoding for multiple rounds.
    function checkUpkeep(bytes calldata) external view override returns (bool upkeepNeeded, bytes memory performData) {
        for (uint256 i = 0; i < nextRoundId; i++) {
            Round storage round = rounds[i];
            if (_isRoundClosable(round, participants[i].length)) {
                return (true, abi.encode(i));
            }
        }
        return (false, bytes(""));
    }

    // TODO (Issue #6): add stronger validation for performData.
    function performUpkeep(bytes calldata performData) external override {
        uint256 roundId = abi.decode(performData, (uint256));
        requestRandomWinner(roundId);
    }

    // TODO (Issue #7): implement pagination helper with boundary-safe behavior.
    function getParticipants(uint256 roundId, uint256 start, uint256 count)
        external
        view
        returns (address[] memory)
    {
        roundId;
        start;
        count;
        revert NotImplemented();
    }

    function getParticipantCount(uint256 roundId) external view returns (uint256) {
        return participants[roundId].length;
    }

    function _assertClosableRound(uint256 roundId, Round storage round) internal view {
        if (round.closeTimestamp == 0) revert InvalidRound();
        if (!_isRoundClosable(round, participants[roundId].length)) revert RoundNotClosable();
    }

    function _isRoundClosable(Round storage round, uint256 participantCount) internal view returns (bool) {
        return round.status == RoundStatus.Open && block.timestamp >= round.closeTimestamp
            && participantCount > 0;
    }

    function _drawPseudoRandomWinner(uint256 roundId, uint256 participantCount)
        internal
        view
        returns (uint256 winnerIndex)
    {
        winnerIndex = uint256(
            keccak256(
                abi.encodePacked(block.timestamp, block.prevrandao, roundId, participantCount, address(this))
            )
        ) % participantCount;
    }

    function _finalizeRound(uint256 roundId, uint256 winnerIndex) internal {
        Round storage round = rounds[roundId];
        address[] storage entries = participants[roundId];

        if (entries.length == 0) revert NoParticipants();

        address winner = entries[winnerIndex];
        round.winner = winner;
        round.status = RoundStatus.Finalized;
        winCount[winner] += 1;

        uint256 pool = uint256(round.entryFee) * entries.length;
        uint256 fee = (pool * instructorFeeBps) / 10_000;
        uint256 winnerPayout = pool - fee;

        accruedInstructorFees += fee;

        (bool ok,) = payable(winner).call{value: winnerPayout}("");
        require(ok, "WINNER_TRANSFER_FAILED");

        emit WinnerFinalized(roundId, winner, winnerPayout, fee);
    }
}
