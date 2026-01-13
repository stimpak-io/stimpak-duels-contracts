// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import "@openzeppelin/contracts/proxy/beacon/BeaconProxy.sol";
import "@openzeppelin/contracts-upgradeable/access/OwnableUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/utils/ReentrancyGuardUpgradeable.sol";
import "./interfaces/ISettings.sol";
import "./interfaces/ITrader.sol";
import "./interfaces/IGameLogic.sol";
import "./library/PoolUtils.sol";
import "./library/StimpakErrors.sol";
import "@openzeppelin/contracts/utils/structs/EnumerableSet.sol";

/**
 * @title CompetitionHub
 * @notice Central hub for managing trading competitions
 * @dev Upgradeable contract that handles competition creation, joining, and management
 */
contract CompetitionHub is
    OwnableUpgradeable,
    UUPSUpgradeable,
    ReentrancyGuardUpgradeable
{
    using SafeERC20 for IERC20;
    using PoolUtils for uint256;
    using EnumerableSet for EnumerableSet.AddressSet;

    // ============ TYPE DECLARATIONS ============

    /**
     * @notice Competition status enum
     */
    enum CompetitionStatus {
        Pending,
        RegistrationOpen,
        Active,
        Ended,
        Finalized,
        Cancelled,
        Elapsed,
        NoContest
    }

    /**
     * @notice Competition details structure
     * @param isHeadToHead Whether it's a head-to-head competition
     * @param status Competition status (0: Pending, 1: RegistrationOpen, 2: Active, 3: Ended, 4: Finalized, 5: Cancelled)
     * @param market Market address for trading
     * @param startTime Competition start time
     * @param endTime Competition end time
     * @param buyInAmount Buy-in amount required
     * @param buyInToken Buy-in token address
     * @param collateralAmount Collateral amount required
     * @param prizePool Total prize pool
     * @param platformFeePool Platform fee pool
     * @param minParticipants Minimum participants required
     * @param maxParticipants Maximum participants allowed
     * @param participants Mapping of participant addresses to participation status
     * @param participantCount Current number of participants
     * @param traderContracts Mapping of participants to their trader contracts
     * @param collateralDeposits Mapping tracking collateral deposits in hub
     * @param winner Winner address (if finalized)
     * @param isFinalized Whether competition is finalized
     * @param isCancelled Whether competition is cancelled
     * @param expirationTime Expiration time for H2H competitions
     * @param proposer Proposer address for H2H competitions
     * @param buffer Buffer period before start after second user joins
     * @param duration Competition duration for H2H competitions
     * @param sponsors Mapping of sponsor addresses to sponsored amounts
     */
    struct CompetitionDetails {
        bool isHeadToHead;
        bool isProtected;
        CompetitionStatus status;
        address market;
        uint256 startTime;
        uint256 endTime;
        uint256 buyInAmount;
        address buyInToken;
        uint256 collateralAmount;
        uint256 prizePool; // Only participant buy-ins (minus platform fees)
        uint256 platformFeePool;
        uint256 sponsorshipPool; // Separate pool for sponsored funds (net amounts)
        uint256 minParticipants;
        uint256 maxParticipants;
        mapping(address => bool) participants;
        uint256 participantCount;
        mapping(address => address) traderContracts;
        mapping(address => uint256) collateralDeposits;
        uint256 totalCollateralDeposited;
        address winner; // Legacy: first place winner (kept for backward compatibility)
        bool isFinalized;
        bool isCancelled;
        uint256 expirationTime; // For H2H expiration
        address proposer; // For H2H reclamation
        uint256 buffer; // Buffer period before start after second user joins
        uint256 duration; // Competition duration for H2H
        mapping(address => uint256) sponsors; // sponsor address => sponsored amount
        mapping(address => uint256) sponsorFees; // sponsor address => fee paid
        // Multi-winner support
        uint8 numWinners; // Number of winners (1-3), defaults to 1
        uint16[3] prizeShares; // Prize shares in basis points (e.g., [6000, 3000, 1000] = 60%, 30%, 10%)
        address[3] winners; // Winner addresses (index 0 = 1st place, etc.)
        // Historical fields - added at end to preserve storage layout
        uint256 initialPrizePool; // Historical: initial prize pool before finalization
        uint256 initialSponsorshipPool; // Historical: initial sponsorship pool before finalization
    }

    struct ParticipantData {
        address userAddress;
        address tradingContractAddress;
        uint256 collateralAmount;
    }

    // ============ STATE VARIABLES ============

    ISettings public settings;
    IGameLogic public gameLogic;
    uint256 public competitionIdCounter;

    mapping(uint256 => CompetitionDetails) internal competitions;
    mapping(uint256 => EnumerableSet.AddressSet) internal participantLists;
    mapping(address => uint256) public nonces; // Nonce tracking for signatures
    mapping(address => bool) public validTraderContracts; // Global mapping to track valid trader contracts
    mapping(uint256 => mapping(address => bool)) public hasWithdrawnNoContest; // Track no contest withdrawals
    mapping(uint256 => bytes32) public competitionTitles; // Custom titles for competitions

    // ============ EVENTS ============

    event CompetitionCreated(
        uint256 indexed competitionId,
        bool isHeadToHead,
        bool isProtected,
        address indexed proposer,
        uint8 numWinners,
        uint16[3] prizeShares
    );
    event CompetitionJoined(uint256 indexed competitionId, address participant);
    event CompetitionAccepted(uint256 indexed competitionId, address opponent);
    event CompetitionStarted(uint256 indexed competitionId);
    event CompetitionFinalized(
        uint256 indexed competitionId,
        address[3] winners,
        uint256[3] payouts,
        uint8 actualWinnerCount
    );
    event CompetitionCancelled(uint256 indexed competitionId);
    event PrizeClaimed(
        uint256 indexed competitionId,
        address claimant,
        uint256 amount
    );
    event TraderDeployed(
        uint256 indexed competitionId,
        address participant,
        address trader
    );
    event CollateralWithdrawn(
        uint256 indexed competitionId,
        address indexed participant,
        uint256 amount
    );
    event CollateralAndPrizeClaimed(
        uint256 indexed competitionId,
        address indexed winner,
        uint256 prizeAmount,
        uint256 collateralAmount
    );
    event CompetitionAutoCancelled(
        uint256 indexed competitionId,
        uint256 participantCount,
        uint256 minParticipants
    );
    event CompetitionStatusChanged(
        uint256 indexed competitionId,
        CompetitionStatus oldStatus,
        CompetitionStatus newStatus
    );
    event CompetitionPrizePoolUpdated(
        uint256 indexed competitionId,
        uint256 oldPrizePool,
        uint256 newPrizePool
    );
    event CompetitionPlatformFeeUpdated(
        uint256 indexed competitionId,
        uint256 oldPlatformFee,
        uint256 newPlatformFee
    );
    event CompetitionParticipantCountUpdated(
        uint256 indexed competitionId,
        uint256 oldCount,
        uint256 newCount
    );
    event CompetitionSponsored(
        uint256 indexed competitionId,
        address indexed sponsor,
        uint256 grossAmount,
        uint256 netAmount,
        uint256 feeAmount
    );
    event CompetitionSponsorshipPoolUpdated(
        uint256 indexed competitionId,
        uint256 oldSponsorshipPool,
        uint256 newSponsorshipPool
    );
    event SponsorshipRefunded(
        uint256 indexed competitionId,
        address indexed sponsor,
        uint256 amount
    );
    event CompetitionProtectionToggled(
        uint256 indexed competitionId,
        bool isProtected,
        address indexed toggler
    );
    event TradeExecuted(
        uint256 indexed competitionId,
        address indexed trader,
        address indexed traderContract,
        bytes32 orderKey,
        uint256 sizeDeltaUsd
    );
    event CompetitionRenewed(
        uint256 indexed competitionId,
        uint256 newExpirationTime,
        uint256 newBuffer,
        uint256 newDuration,
        address indexed renewer
    );
    event CompetitionFinalizedAsNoContest(
        uint256 indexed competitionId,
        uint256 refundAmountPerParticipant
    );
    event NoContestRefundClaimed(
        uint256 indexed competitionId,
        address indexed participant,
        uint256 refundAmount,
        uint256 collateralAmount
    );
    event CompetitionTitleSet(
        uint256 indexed competitionId,
        address indexed setter,
        bytes32 title
    );

    // ============ MODIFIERS ============

    modifier onlyAdmin() {
        if (msg.sender != settings.adminContract())
            revert StimpakErrors.NotAdmin();
        _;
    }

    modifier onlyCompetitionManagerOrOwner(uint256 _competitionId) {
        CompetitionDetails storage comp = competitions[_competitionId];
        if (
            comp.proposer != msg.sender &&
            !settings.hasRole(settings.COMPETITION_MANAGER(), msg.sender) &&
            msg.sender != settings.adminContract()
        ) revert StimpakErrors.NotAuthorized();
        _;
    }

    /// @custom:oz-upgrades-unsafe-allow constructor
    constructor() {
        _disableInitializers();
    }

    /**
     * @notice Initializes the CompetitionHub contract
     * @param _settings Address of the Settings contract
     * @param _gameLogic Address of the GameLogic contract
     * @param _startingCompetitionId Starting competition ID (use 1 for fresh deploy, or maxId+1 for migration)
     */
    function initialize(
        address _settings,
        address _gameLogic,
        uint256 _startingCompetitionId
    ) public initializer {
        __Ownable_init_unchained(msg.sender);
        __UUPSUpgradeable_init_unchained();
        __ReentrancyGuard_init_unchained();
        settings = ISettings(_settings);
        gameLogic = IGameLogic(_gameLogic);
        competitionIdCounter = _startingCompetitionId > 0
            ? _startingCompetitionId
            : 1;
    }

    /**
     * @notice Authorizes contract upgrades
     * @dev Only callable by owner
     * @param newImplementation Address of the new implementation
     */
    function _authorizeUpgrade(
        address newImplementation
    ) internal override onlyOwner {}

    // ============ INTERNAL FUNCTIONS ============

    /**
     * @dev Internal helper to set collateral deposit and update total
     */
    function _setCollateralDeposit(
        uint256 _competitionId,
        address _participant,
        uint256 _amount
    ) internal {
        CompetitionDetails storage comp = competitions[_competitionId];
        uint256 oldAmount = comp.collateralDeposits[_participant];
        comp.collateralDeposits[_participant] = _amount;

        // Update total collateral tracking
        if (_amount > oldAmount) {
            comp.totalCollateralDeposited += (_amount - oldAmount);
        } else if (oldAmount > _amount) {
            comp.totalCollateralDeposited -= (oldAmount - _amount);
        }
    }

    /**
     * @dev Internal helper to clear collateral deposit and update total
     */
    function _clearCollateralDeposit(
        uint256 _competitionId,
        address _participant
    ) internal {
        CompetitionDetails storage comp = competitions[_competitionId];
        uint256 amount = comp.collateralDeposits[_participant];
        if (amount > 0) {
            comp.collateralDeposits[_participant] = 0;
            comp.totalCollateralDeposited -= amount;
        }
    }

    /**
     * @dev Internal helper to transfer participation funds (buy-in + collateral)
     */
    function _transferParticipationFunds(
        address _buyInToken,
        uint256 _buyInAmount,
        uint256 _collateralAmount
    ) internal {
        IERC20(_buyInToken).safeTransferFrom(
            msg.sender,
            address(this),
            _buyInAmount
        );
        IERC20(settings.usdc()).safeTransferFrom(
            msg.sender,
            address(this),
            _collateralAmount
        );
    }

    /**
     * @dev Internal helper to update prize pools
     */
    function _updatePrizePools(
        uint256 _competitionId,
        uint256 _buyInAmount
    ) internal returns (uint256 platformFee, uint256 prizePool) {
        CompetitionDetails storage comp = competitions[_competitionId];
        (platformFee, prizePool) = PoolUtils.calculatePoolDistribution(
            _buyInAmount,
            settings.platformFeePercentage()
        );
        comp.prizePool += prizePool;
        comp.initialPrizePool += prizePool;
        comp.platformFeePool += platformFee;
    }

    // ============ ADMIN FUNCTIONS ============

    /**
     * @notice Sets a custom title for a competition (requires title fee from settings)
     * @param _competitionId Competition ID to set title for
     * @param _title Custom title for the competition (bytes32)
     */
    function setCompetitionTitle(
        uint256 _competitionId,
        bytes32 _title
    ) public onlyCompetitionManagerOrOwner(_competitionId) {
        CompetitionDetails storage comp = competitions[_competitionId];
        if (comp.proposer == address(0))
            revert StimpakErrors.CompetitionNotFound();

        // Check if caller is admin contract - if so, bypass fee and allow empty title
        bool isAdminCall = msg.sender == settings.adminContract();

        // Validate title unless it's an admin blanking it out
        if (!isAdminCall || _title != bytes32(0)) {
            if (_title == bytes32(0)) revert StimpakErrors.EmptyTitle();
            if (!gameLogic.validateTitleLength(_title))
                revert StimpakErrors.TitleTooLong();
        }

        // Only charge fee if title hasn't been set before (not admin call and title is currently empty)
        if (!isAdminCall && competitionTitles[_competitionId] == bytes32(0)) {
            uint256 titleFeeAmount = settings.titleFee();
            IERC20(settings.usdc()).safeTransferFrom(
                msg.sender,
                address(this),
                titleFeeAmount
            );
            comp.platformFeePool += titleFeeAmount;
        }

        // Set the title
        competitionTitles[_competitionId] = _title;

        emit CompetitionTitleSet(_competitionId, msg.sender, _title);
    }

    // ============ EXTERNAL FUNCTIONS - COMPETITION CREATION ============

    /**
     * @notice Proposes a head-to-head competition
     * @param _market Market address for trading
     * @param _collateralAmount Collateral amount required
     * @param _buyInAmount Buy-in amount required
     * @param _buyInToken Buy-in token address
     * @param _buffer Buffer period before start
     * @param _duration Competition duration
     * @param _expirationDuration How long the competition proposal lasts (in seconds)
     * @param _isProtected Whether this competition requires signature verification to join
     */
    function proposeHeadToHeadCompetition(
        address _market,
        uint256 _collateralAmount,
        uint256 _buyInAmount,
        address _buyInToken,
        uint256 _buffer,
        uint256 _duration,
        uint256 _expirationDuration,
        bool _isProtected,
        bytes32 _title
    ) external nonReentrant returns (uint256) {
        if (settings.competitionCreationPaused())
            revert StimpakErrors.CreationPaused();

        // Call GameLogic to handle validation and logic
        gameLogic.handleProposeH2H(
            msg.sender,
            competitionIdCounter,
            _market,
            _collateralAmount,
            _buyInAmount,
            _buyInToken,
            _duration,
            _buffer,
            _expirationDuration
        );

        // Set up competition storage BEFORE transfers (checks-effects-interactions)
        CompetitionDetails storage comp = competitions[competitionIdCounter];
        comp.isHeadToHead = true;
        comp.isProtected = _isProtected;
        comp.status = CompetitionStatus.Pending;
        comp.market = _market;
        comp.buyInAmount = _buyInAmount;
        comp.buyInToken = _buyInToken;
        comp.collateralAmount = _collateralAmount;
        comp.minParticipants = 2;
        comp.maxParticipants = 2;
        comp.buffer = _buffer;
        comp.duration = _duration;
        comp.startTime = 0;
        comp.endTime = 0;
        comp.expirationTime = block.timestamp + _expirationDuration;
        comp.proposer = msg.sender;
        comp.participants[msg.sender] = true;
        comp.participantCount = 1;

        // H2H is always single winner
        comp.numWinners = 1;
        comp.prizeShares = [10000, 0, 0]; // 100% to winner

        _setCollateralDeposit(
            competitionIdCounter,
            msg.sender,
            _collateralAmount
        );

        participantLists[competitionIdCounter].add(msg.sender);

        // Calculate and set initial prize pools
        (uint256 platformFee, uint256 prizePool) = PoolUtils
            .calculatePoolDistribution(
                _buyInAmount,
                settings.platformFeePercentage()
            );
        comp.prizePool = prizePool;
        comp.initialPrizePool = prizePool;
        comp.platformFeePool = platformFee;

        // Transfer funds to hub AFTER state updates
        _transferParticipationFunds(
            _buyInToken,
            _buyInAmount,
            _collateralAmount
        );

        emit CompetitionCreated(
            competitionIdCounter,
            true,
            _isProtected,
            msg.sender,
            comp.numWinners,
            comp.prizeShares
        );

        uint256 createdCompetitionId = competitionIdCounter;
        unchecked {
            competitionIdCounter++;
        }

        // Set title after competition ID is finalized
        if (_title != bytes32(0)) {
            setCompetitionTitle(createdCompetitionId, _title);
        }

        return createdCompetitionId;
    }

    /**
     * @notice Accepts a head-to-head competition proposal
     * @param _competitionId Competition ID to accept
     * @param _expiration Signature expiration timestamp (ignored for public competitions)
     * @param _signature EIP-712 signature for authorization (ignored for public competitions)
     */
    function acceptHeadToHeadCompetition(
        uint256 _competitionId,
        uint256 _expiration,
        bytes memory _signature
    ) external nonReentrant {
        CompetitionDetails storage comp = competitions[_competitionId];
        if (comp.status != CompetitionStatus.Pending)
            revert StimpakErrors.NotPending();
        if (block.timestamp > comp.expirationTime)
            revert StimpakErrors.Expired();
        if (comp.participantCount != 1) revert StimpakErrors.AlreadyAccepted();
        if (comp.proposer == msg.sender) revert StimpakErrors.CannotAcceptOwn();

        // Only verify signature and call GameLogic if competition is protected
        if (comp.isProtected) {
            // Call GameLogic to handle validation and logic - this now increments nonce atomically
            gameLogic.handleAcceptH2H(
                msg.sender,
                _competitionId,
                _expiration,
                _signature
            );
        }

        comp.participants[msg.sender] = true;
        comp.participantCount = 2;
        _setCollateralDeposit(
            _competitionId,
            msg.sender,
            comp.collateralAmount
        );

        participantLists[_competitionId].add(msg.sender);

        // Update prize pools using helper function
        _updatePrizePools(_competitionId, comp.buyInAmount);

        uint8 oldStatus = uint8(comp.status);
        comp.status = CompetitionStatus.Active;
        comp.startTime = block.timestamp + comp.buffer;
        comp.endTime = comp.startTime + comp.duration; // Use accepted duration instead of fixed 24 hours

        // Transfer funds AFTER state updates
        _transferParticipationFunds(
            comp.buyInToken,
            comp.buyInAmount,
            comp.collateralAmount
        );

        emit CompetitionAccepted(_competitionId, msg.sender);
        emit CompetitionStarted(_competitionId);
        emit CompetitionStatusChanged(
            _competitionId,
            CompetitionStatus(oldStatus),
            comp.status
        );
    }

    /**
     * @notice Creates a deathmatch competition as admin (without joining or transferring funds)
     * @dev Only callable by admin contract
     */
    function createAdminDeathmatchCompetition(
        address _market,
        uint256 _collateralAmount,
        uint256 _startTime,
        uint256 _endTime,
        uint256 _buyInAmount,
        address _buyInToken,
        uint256 _minParticipants,
        uint256 _maxParticipants,
        bytes32 _title,
        address _proposer,
        uint8 _numWinners,
        uint16[3] memory _prizeShares
    ) external onlyAdmin nonReentrant {
        gameLogic.validateMultiWinnerParams(_numWinners, _prizeShares);

        gameLogic.handleCreateDeathmatch(
            _proposer,
            competitionIdCounter,
            _market,
            _collateralAmount,
            _startTime,
            _endTime,
            _buyInAmount,
            _buyInToken,
            _minParticipants,
            _maxParticipants
        );

        CompetitionDetails storage comp = competitions[competitionIdCounter];
        comp.isHeadToHead = false;
        comp.isProtected = false;
        comp.status = CompetitionStatus.RegistrationOpen;
        comp.market = _market;
        comp.startTime = _startTime;
        comp.endTime = _endTime;
        comp.buyInAmount = _buyInAmount;
        comp.buyInToken = _buyInToken;
        comp.collateralAmount = _collateralAmount;
        comp.minParticipants = _minParticipants;
        comp.maxParticipants = _maxParticipants;
        comp.participantCount = 0;
        comp.proposer = _proposer;
        comp.numWinners = _numWinners;
        comp.prizeShares = _prizeShares;

        if (_title != bytes32(0)) {
            competitionTitles[competitionIdCounter] = _title;
        }

        emit CompetitionCreated(
            competitionIdCounter,
            false,
            false,
            _proposer,
            _numWinners,
            _prizeShares
        );
        unchecked {
            competitionIdCounter++;
        }
    }

    /**
     * @notice Creates a deathmatch competition (user joins as first participant)
     */
    function createDeathmatchCompetition(
        address _market,
        uint256 _collateralAmount,
        uint256 _startTime,
        uint256 _endTime,
        uint256 _buyInAmount,
        address _buyInToken,
        uint256 _minParticipants,
        bool _isProtected,
        bytes32 _title,
        uint8 _numWinners,
        uint16[3] memory _prizeShares
    ) external nonReentrant returns (uint256) {
        if (settings.competitionCreationPaused())
            revert StimpakErrors.CreationPaused();

        gameLogic.validateMultiWinnerParams(_numWinners, _prizeShares);

        gameLogic.handleCreateDeathmatch(
            msg.sender,
            competitionIdCounter,
            _market,
            _collateralAmount,
            _startTime,
            _endTime,
            _buyInAmount,
            _buyInToken,
            _minParticipants,
            type(uint256).max
        );

        CompetitionDetails storage comp = competitions[competitionIdCounter];
        comp.isHeadToHead = false;
        comp.isProtected = _isProtected;
        comp.status = CompetitionStatus.RegistrationOpen;
        comp.market = _market;
        comp.startTime = _startTime;
        comp.endTime = _endTime;
        comp.buyInAmount = _buyInAmount;
        comp.buyInToken = _buyInToken;
        comp.collateralAmount = _collateralAmount;
        comp.minParticipants = _minParticipants;
        comp.maxParticipants = type(uint256).max;
        comp.proposer = msg.sender;
        comp.participants[msg.sender] = true;
        comp.participantCount = 1;
        comp.numWinners = _numWinners;
        comp.prizeShares = _prizeShares;

        _setCollateralDeposit(
            competitionIdCounter,
            msg.sender,
            _collateralAmount
        );
        participantLists[competitionIdCounter].add(msg.sender);

        (uint256 platformFee, uint256 prizePool) = PoolUtils
            .calculatePoolDistribution(
                _buyInAmount,
                settings.platformFeePercentage()
            );
        comp.prizePool = prizePool;
        comp.initialPrizePool = prizePool;
        comp.platformFeePool = platformFee;

        _transferParticipationFunds(
            _buyInToken,
            _buyInAmount,
            _collateralAmount
        );

        emit CompetitionCreated(
            competitionIdCounter,
            false,
            _isProtected,
            msg.sender,
            _numWinners,
            _prizeShares
        );
        emit CompetitionJoined(competitionIdCounter, msg.sender);

        uint256 createdCompetitionId = competitionIdCounter;
        unchecked {
            competitionIdCounter++;
        }

        if (_title != bytes32(0)) {
            setCompetitionTitle(createdCompetitionId, _title);
        }

        return createdCompetitionId;
    }

    // ============ EXTERNAL FUNCTIONS - COMPETITION PARTICIPATION ============

    /**
     * @notice Sponsors a competition by adding to the prize pool
     * @param _competitionId Competition ID to sponsor
     * @param _amount Amount to add to prize pool
     */
    function sponsorCompetition(
        uint256 _competitionId,
        uint256 _amount
    ) external nonReentrant {
        if (_amount == 0) revert StimpakErrors.AmountZero();

        CompetitionDetails storage comp = competitions[_competitionId];
        if (getEffectiveStatus(_competitionId) >= 3)
            revert StimpakErrors.NotOpenForSponsorship();

        // Calculate sponsor fee
        uint256 sponsorFee = settings.calculateSponsorFee(msg.sender, _amount);
        uint256 netAmount = _amount - sponsorFee;

        // Transfer sponsorship amount
        IERC20(comp.buyInToken).safeTransferFrom(
            msg.sender,
            address(this),
            _amount
        );

        // Add fee to platform fee pool if there is a fee
        if (sponsorFee > 0) {
            comp.platformFeePool += sponsorFee;
        }

        // Increment the sponsor's total (gross amount for tracking)
        comp.sponsors[msg.sender] += _amount;
        comp.sponsorFees[msg.sender] += sponsorFee;

        // Add net amount to separate sponsorship pool
        uint256 oldSponsorshipPool = comp.sponsorshipPool;
        comp.sponsorshipPool += netAmount;
        comp.initialSponsorshipPool += netAmount;

        emit CompetitionSponsored(
            _competitionId,
            msg.sender,
            _amount,
            netAmount,
            sponsorFee
        );
        emit CompetitionSponsorshipPoolUpdated(
            _competitionId,
            oldSponsorshipPool,
            comp.sponsorshipPool
        );
    }

    /**
     * @notice Joins a competition (with conditional signature verification)
     * @param _competitionId Competition ID to join
     * @param _expiration Signature expiration timestamp (ignored for public competitions)
     * @param _signature EIP-712 signature for authorization (ignored for public competitions)
     */
    function joinCompetition(
        uint256 _competitionId,
        uint256 _expiration,
        bytes memory _signature
    ) external nonReentrant {
        CompetitionDetails storage comp = competitions[_competitionId];

        if (
            getEffectiveStatus(_competitionId) !=
            uint8(CompetitionStatus.RegistrationOpen)
        ) revert StimpakErrors.NotOpenForRegistration();
        if (comp.participantCount >= comp.maxParticipants)
            revert StimpakErrors.CompetitionFull();
        if (block.timestamp >= comp.startTime)
            revert StimpakErrors.AlreadyStarted();
        if (comp.participants[msg.sender]) revert StimpakErrors.AlreadyJoined();

        // Only verify signature and call GameLogic if competition is protected
        if (comp.isProtected) {
            // Call GameLogic to handle validation and logic - this now increments nonce atomically
            gameLogic.handleJoinCompetition(
                msg.sender,
                _competitionId,
                _expiration,
                _signature
            );
        }

        // Update state BEFORE transfers (checks-effects-interactions)
        comp.participants[msg.sender] = true;
        uint256 oldParticipantCount = comp.participantCount;
        comp.participantCount++;
        _setCollateralDeposit(
            _competitionId,
            msg.sender,
            comp.collateralAmount
        );

        participantLists[_competitionId].add(msg.sender);

        // Update prize pools using helper function
        _updatePrizePools(_competitionId, comp.buyInAmount);

        // Transfer funds AFTER state updates
        _transferParticipationFunds(
            comp.buyInToken,
            comp.buyInAmount,
            comp.collateralAmount
        );

        emit CompetitionJoined(_competitionId, msg.sender);
        emit CompetitionParticipantCountUpdated(
            _competitionId,
            oldParticipantCount,
            comp.participantCount
        );
    }

    // ============ EXTERNAL FUNCTIONS - TRADING ============

    /**
     * @notice Initializes a trade for a participant
     * @param _competitionId Competition ID
     * @param _collateralAmountUsdc Collateral amount in USDC
     * @param _acceptablePrice Acceptable price for the trade
     * @param _size Trade size
     * @param _collateral Collateral for the trade
     * @param _isLong Whether it's a long position
     * @param _triggerPrice Trigger price for the order (0 = market order, >0 = limit/stop order)
     * @param _isStopOrder Whether this is a stop order (only applies when _triggerPrice > 0)
     */
    function initTrade(
        uint256 _competitionId,
        uint256 _collateralAmountUsdc,
        uint256 _acceptablePrice,
        uint256 _size,
        uint256 _collateral,
        bool _isLong,
        uint256 _triggerPrice,
        bool _isStopOrder
    ) external payable nonReentrant {
        CompetitionDetails storage comp = competitions[_competitionId];
        if (
            getEffectiveStatus(_competitionId) !=
            uint8(CompetitionStatus.Active)
        ) revert StimpakErrors.NotActive();

        // For H2H competitions, check that buffer period has elapsed
        if (comp.isHeadToHead) {
            if (block.timestamp < comp.startTime)
                revert StimpakErrors.BufferNotElapsed();
        }

        if (!comp.participants[msg.sender])
            revert StimpakErrors.NotParticipant();
        if (comp.traderContracts[msg.sender] != address(0))
            revert StimpakErrors.TraderAlreadyDeployed();
        if (comp.collateralDeposits[msg.sender] < _collateralAmountUsdc)
            revert StimpakErrors.InsufficientCollateral();

        // Call GameLogic to handle validation and logic
        gameLogic.handleInitTrade(
            msg.sender,
            _competitionId,
            _collateralAmountUsdc,
            _acceptablePrice,
            _size,
            _collateral,
            _isLong,
            _triggerPrice,
            _isStopOrder
        );

        // Deploy Trader contract
        address trader = address(
            new BeaconProxy(
                settings.traderBeacon(),
                abi.encodeCall(
                    ITrader.initialize,
                    (
                        address(this),
                        msg.sender,
                        address(settings),
                        _competitionId
                    )
                )
            )
        );
        comp.traderContracts[msg.sender] = trader;

        // Mark this trader contract as valid for efficient access control
        validTraderContracts[trader] = true;

        emit TraderDeployed(_competitionId, msg.sender, trader);

        // Transfer actual collateral deposits to Trader (not the original amount)
        uint256 collateralAmount = comp.collateralDeposits[msg.sender];
        IERC20(settings.usdc()).safeTransfer(trader, collateralAmount);
        ITrader(trader).initCollateral(collateralAmount);
        _clearCollateralDeposit(_competitionId, msg.sender);

        // Execute first trade (market orders use triggerPrice=0, isStopOrder=false)
        ITrader(trader).openPosition{value: msg.value}(
            _collateralAmountUsdc,
            _acceptablePrice,
            _size,
            _collateral,
            _isLong,
            _triggerPrice,
            _isStopOrder
        );
    }

    // ============ EXTERNAL FUNCTIONS - COMPETITION MANAGEMENT ============

    /**
     * @notice Finalize a competition with winners and optionally withdraw collateral
     * @dev Supports both single-winner (backward compat) and multi-winner competitions
     * @param _competitionId Competition ID to finalize
     * @param _winners Array of winner addresses in order [1st, 2nd, 3rd] - for single winner, use [winner, address(0), address(0)]
     * @param _expiration Signature expiration timestamp
     * @param _signature EIP712 signature for authorization
     * @param _withdrawCollateral Whether to also withdraw collateral from trader contracts
     */
    function finalizeCompetition(
        uint256 _competitionId,
        address[3] memory _winners,
        uint256 _expiration,
        bytes memory _signature,
        bool _withdrawCollateral
    ) external nonReentrant {
        CompetitionDetails storage comp = competitions[_competitionId];
        uint8 effStatus = getEffectiveStatus(_competitionId);
        if (effStatus != uint8(CompetitionStatus.Ended))
            revert StimpakErrors.InvalidStatus();
        if (comp.isFinalized) revert StimpakErrors.AlreadyFinalized();

        // Special case: address(0) as first winner means no contest
        if (_winners[0] == address(0)) {
            _finalizeAsNoContest(_competitionId, _expiration, _signature);
            return;
        }

        // Get adjusted prize shares based on participant count
        (uint16[3] memory adjustedShares, uint8 actualWinners) = gameLogic
            .calculateAdjustedPrizeShares(
                comp.numWinners,
                comp.prizeShares,
                comp.participantCount
            );

        if (actualWinners == 0) revert StimpakErrors.InvalidWinnerCount();

        // Validate winners
        for (uint8 i = 0; i < actualWinners; i++) {
            if (_winners[i] == address(0))
                revert StimpakErrors.InvalidWinnerCount();
            if (!comp.participants[_winners[i]])
                revert StimpakErrors.WinnerNotParticipant();

            // Check for duplicates
            for (uint8 j = 0; j < i; j++) {
                if (_winners[i] == _winners[j])
                    revert StimpakErrors.DuplicateWinner();
            }
        }

        // Verify caller is authorized (must be one of the winners or competition manager)
        bool isWinner = false;
        for (uint8 i = 0; i < actualWinners; i++) {
            if (_winners[i] == msg.sender) {
                isWinner = true;
                break;
            }
        }
        if (
            !isWinner &&
            !settings.hasRole(settings.COMPETITION_MANAGER(), msg.sender)
        ) revert StimpakErrors.NotAuthorized();

        // Call GameLogic to handle validation and logic - signature includes all winners
        gameLogic.handleFinalizeCompetition(
            _competitionId,
            _winners,
            _expiration,
            _signature
        );

        comp.isFinalized = true;
        uint8 oldStatus = uint8(comp.status);
        comp.status = CompetitionStatus.Finalized;
        comp.winner = _winners[0]; // Legacy field - first place winner
        comp.winners = _winners;

        // Transfer platform fees
        if (comp.platformFeePool > 0) {
            IERC20(comp.buyInToken).safeTransfer(
                settings.uiFeeReceiver(),
                comp.platformFeePool
            );
            comp.platformFeePool = 0;
        }

        // Calculate total pool and distribute to winners
        uint256 totalPool = comp.prizePool + comp.sponsorshipPool;
        uint256[3] memory payouts;

        if (totalPool > 0) {
            uint256 distributed;
            for (uint8 i = 0; i < actualWinners; i++) {
                if (i == actualWinners - 1) {
                    // Last winner gets remainder to handle rounding
                    payouts[i] = totalPool - distributed;
                } else {
                    payouts[i] = (totalPool * adjustedShares[i]) / 10000;
                    distributed += payouts[i];
                }

                if (payouts[i] > 0) {
                    IERC20(comp.buyInToken).safeTransfer(
                        _winners[i],
                        payouts[i]
                    );
                    emit PrizeClaimed(_competitionId, _winners[i], payouts[i]);
                }
            }
            comp.prizePool = 0;
            comp.sponsorshipPool = 0;
        }

        // Optionally withdraw collateral for the CALLER only (not all winners)
        // Other winners can withdraw their own collateral separately when they choose
        if (_withdrawCollateral && isWinner) {
            address traderContract = comp.traderContracts[msg.sender];
            if (traderContract != address(0)) {
                try
                    ITrader(traderContract).withdrawCollateralToTrader(0)
                returns (uint256 withdrawn) {
                    if (withdrawn > 0) {
                        emit CollateralWithdrawn(
                            _competitionId,
                            msg.sender,
                            withdrawn
                        );
                    }
                } catch {
                    // Continue if collateral withdrawal fails
                }
            }
        }

        emit CompetitionFinalized(
            _competitionId,
            _winners,
            payouts,
            actualWinners
        );

        emit CompetitionStatusChanged(
            _competitionId,
            CompetitionStatus(oldStatus),
            comp.status
        );
    }

    /**
     * @notice Internal function to finalize competition as no contest
     * @param _competitionId Competition ID
     * @param _expiration Signature expiration
     * @param _signature Signature for authorization
     */
    function _finalizeAsNoContest(
        uint256 _competitionId,
        uint256 _expiration,
        bytes memory _signature
    ) internal {
        CompetitionDetails storage comp = competitions[_competitionId];

        // Validate signature with all zeros as winners array (indicating no contest)
        address[3] memory noWinners = [address(0), address(0), address(0)];
        gameLogic.handleFinalizeCompetition(
            _competitionId,
            noWinners,
            _expiration,
            _signature
        );

        // Update competition state
        comp.isFinalized = true;
        uint8 oldStatus = uint8(comp.status);
        comp.status = CompetitionStatus.NoContest;
        comp.winner = address(0); // No winner

        // Transfer platform fees to fee receiver
        uint256 platformFeeAmount = comp.platformFeePool;
        if (platformFeeAmount > 0) {
            comp.platformFeePool = 0;
            IERC20(comp.buyInToken).safeTransfer(
                settings.uiFeeReceiver(),
                platformFeeAmount
            );
        }

        // Calculate refund amount per participant (buy-in minus platform fee portion)
        uint256 platformFeePerParticipant = comp.participantCount > 0
            ? platformFeeAmount / comp.participantCount
            : 0;
        uint256 refundPerParticipant = comp.buyInAmount -
            platformFeePerParticipant;

        emit CompetitionFinalizedAsNoContest(
            _competitionId,
            refundPerParticipant
        );
        emit CompetitionStatusChanged(
            _competitionId,
            CompetitionStatus(oldStatus),
            comp.status
        );
    }

    /**
     * @notice Cancels a competition and withdraws funds for caller (if single participant)
     * @dev Can be called by competition owner/manager OR any participant when not enough participants joined
     * @param _competitionId Competition ID to cancel
     */
    function cancelCompetition(uint256 _competitionId) external nonReentrant {
        CompetitionDetails storage comp = competitions[_competitionId];
        if (comp.proposer == address(0))
            revert StimpakErrors.CompetitionNotFound();

        // Check caller authorization
        bool isOwnerOrManager = comp.proposer == msg.sender ||
            settings.hasRole(settings.COMPETITION_MANAGER(), msg.sender) ||
            owner() == msg.sender ||
            msg.sender == settings.adminContract();

        uint8 effectiveStatus = getEffectiveStatus(_competitionId);
        bool isElapsed = effectiveStatus == uint8(CompetitionStatus.Elapsed);
        bool isPendingOrRegistration = comp.status ==
            CompetitionStatus.Pending ||
            comp.status == CompetitionStatus.RegistrationOpen;
        bool belowMinParticipants = comp.participantCount <
            comp.minParticipants;

        // Authorization rules:
        // 1. Owner/Admin: Can cancel before start if below minParticipants
        // 2. Anyone: Can cancel when elapsed (to trigger refunds)
        if (isOwnerOrManager) {
            // Owner/admin can cancel if: (pending/registration AND below min) OR elapsed
            if (
                !isElapsed && !(isPendingOrRegistration && belowMinParticipants)
            ) revert StimpakErrors.CannotCancelActive();
        } else {
            // Non-owner can only cancel when elapsed
            if (!isElapsed) revert StimpakErrors.NotAuthorized();
        }

        uint8 oldStatus = uint8(comp.status);
        comp.status = CompetitionStatus.Cancelled; // Cancelled
        comp.isCancelled = true;

        // Refund all participants (max ~3-4 due to minParticipants constraint)
        uint256 participantCount = comp.participantCount;
        uint256 buyInAmount = comp.buyInAmount;

        for (uint256 i = 0; i < participantCount; i++) {
            address participant = participantLists[_competitionId].at(i);
            uint256 collateralAmount = comp.collateralDeposits[participant];

            // Clear participant state
            _clearCollateralDeposit(_competitionId, participant);
            comp.participants[participant] = false;

            // Calculate participant's total refund (buy-in + any sponsorship they made)
            uint256 sponsorAmount = comp.sponsors[participant];
            uint256 participantRefund = buyInAmount + sponsorAmount;

            // Transfer participant's buy-in + sponsor refund
            if (participantRefund > 0) {
                IERC20(comp.buyInToken).safeTransfer(
                    participant,
                    participantRefund
                );
                emit PrizeClaimed(
                    _competitionId,
                    participant,
                    participantRefund
                );
            }

            // Calculate and reduce pools for this participant
            (uint256 buyInFee, ) = PoolUtils.calculatePoolDistribution(
                buyInAmount,
                settings.platformFeePercentage()
            );

            // Reduce sponsorship pool by the participant's contribution
            uint256 sponsorFee = comp.sponsorFees[participant];
            uint256 netSponsorAmount = 0;
            if (sponsorAmount > sponsorFee) {
                netSponsorAmount = sponsorAmount - sponsorFee;
            }

            if (comp.sponsorshipPool >= netSponsorAmount) {
                comp.sponsorshipPool -= netSponsorAmount;
            } else {
                comp.sponsorshipPool = 0;
            }

            // Reduce platform fee pool by participant's fees (buy-in fee + sponsor fee)
            uint256 totalParticipantFees = buyInFee + sponsorFee;
            if (comp.platformFeePool >= totalParticipantFees) {
                comp.platformFeePool -= totalParticipantFees;
            } else {
                comp.platformFeePool = 0;
            }

            // Clear participant's sponsor amounts
            comp.sponsors[participant] = 0;
            comp.sponsorFees[participant] = 0;

            // Transfer collateral back to participant
            if (collateralAmount > 0) {
                IERC20(settings.usdc()).safeTransfer(
                    participant,
                    collateralAmount
                );
                emit CollateralWithdrawn(
                    _competitionId,
                    participant,
                    collateralAmount
                );
            }
        }

        // Reset pools and participant count
        comp.prizePool = 0;
        comp.participantCount = 0;

        emit CompetitionCancelled(_competitionId);
        emit CompetitionStatusChanged(
            _competitionId,
            CompetitionStatus(oldStatus),
            comp.status
        );
    }

    /**
     * @notice Toggle the protected status of a competition
     * @dev Only the competition proposer (owner) can toggle protection status
     * @param _competitionId Competition ID to toggle protection for
     * @param _isProtected New protection status (true = requires signature, false = open)
     */
    function toggleCompetitionProtection(
        uint256 _competitionId,
        bool _isProtected
    ) external nonReentrant onlyCompetitionManagerOrOwner(_competitionId) {
        if (_competitionId >= competitionIdCounter)
            revert StimpakErrors.CompetitionNotFound();

        CompetitionDetails storage comp = competitions[_competitionId];
        if (comp.isCancelled) revert StimpakErrors.Cancelled();
        if (comp.isFinalized) revert StimpakErrors.Finalized();

        // Can only change protection status before competition becomes active
        uint8 effStatus = getEffectiveStatus(_competitionId);
        if (
            effStatus != uint8(CompetitionStatus.Pending) &&
            effStatus != uint8(CompetitionStatus.RegistrationOpen) &&
            effStatus != uint8(CompetitionStatus.Elapsed)
        ) revert StimpakErrors.CannotChangeAfterStart();

        // Update the protection status
        comp.isProtected = _isProtected;

        emit CompetitionProtectionToggled(
            _competitionId,
            _isProtected,
            msg.sender
        );
    }

    /**
     * @notice Renew an expired H2H competition with new parameters
     * @param _competitionId Competition ID to renew
     * @param _expirationDuration New expiration duration in seconds (from now)
     * @param _buffer New buffer time in seconds before competition starts
     * @param _duration New competition duration in seconds
     */
    function renewCompetition(
        uint256 _competitionId,
        uint256 _expirationDuration,
        uint256 _buffer,
        uint256 _duration
    ) external nonReentrant onlyCompetitionManagerOrOwner(_competitionId) {
        CompetitionDetails storage comp = competitions[_competitionId];

        // Validate competition is H2H and eligible for renewal
        if (!comp.isHeadToHead) revert StimpakErrors.OnlyH2HRenewals();
        if (comp.status != CompetitionStatus.Pending)
            revert StimpakErrors.MustBePending();
        if (
            getEffectiveStatus(_competitionId) !=
            uint8(CompetitionStatus.Elapsed)
        ) revert StimpakErrors.MustBeElapsed();
        if (comp.participantCount != 1)
            revert StimpakErrors.MustHaveOneParticipant();

        // Validate new parameters against settings
        uint256 minExpiry = settings.minH2HExpiry();
        uint256 maxExpiry = settings.maxH2HExpiry();
        if (_expirationDuration < minExpiry)
            revert StimpakErrors.ExpirationTooShort();
        if (_expirationDuration > maxExpiry)
            revert StimpakErrors.ExpirationTooLong();

        uint256 minBuffer = settings.minH2HBuffer();
        uint256 maxBuffer = settings.maxH2HBuffer();
        if (_buffer < minBuffer) revert StimpakErrors.BufferTooShort();
        if (_buffer > maxBuffer) revert StimpakErrors.BufferTooLong();

        if (_duration < settings.minCompetitionDuration())
            revert StimpakErrors.DurationTooShort();

        // Update competition parameters
        comp.expirationTime = block.timestamp + _expirationDuration;
        comp.buffer = _buffer;
        comp.duration = _duration;

        // Emit renewal event
        emit CompetitionRenewed(
            _competitionId,
            comp.expirationTime,
            _buffer,
            _duration,
            msg.sender
        );
    }

    // ============ VIEW FUNCTIONS ============

    /**
     * @notice Checks if an address is a valid trader contract
     * @param traderContract The address to check
     * @return True if the address is a valid trader contract
     */
    function isValidTraderContract(
        address traderContract
    ) external view returns (bool) {
        return validTraderContracts[traderContract];
    }

    /**
     * @notice Gets the trader contract address for a participant
     * @param competitionId Competition ID
     * @param participant Participant address
     * @return The trader contract address (address(0) if not found)
     */
    function getTraderContract(
        uint256 competitionId,
        address participant
    ) external view returns (address) {
        return competitions[competitionId].traderContracts[participant];
    }

    /**
     * @notice Checks if a competition is protected (requires signature to join)
     * @param competitionId Competition ID to check
     * @return Whether the competition is protected
     */
    function isCompetitionProtected(
        uint256 competitionId
    ) external view returns (bool) {
        return competitions[competitionId].isProtected;
    }

    /**
     * @notice Gets competition data
     * @param competitionId Competition ID to query
     * @return isHeadToHead Whether it's a head-to-head competition
     * @return isProtected Whether the competition requires signature to join
     * @return status Competition status
     * @return market Market address
     * @return startTime Start time
     * @return endTime End time
     * @return buyInAmount Buy-in amount
     * @return buyInToken Buy-in token address
     * @return collateralAmount Collateral amount
     * @return prizePool Prize pool (participant buy-ins only)
     * @return platformFeePool Platform fee pool
     * @return sponsorshipPool Sponsorship pool (sponsored funds)
     * @return minParticipants Minimum participants
     * @return maxParticipants Maximum participants
     * @return winner Winner address
     * @return isFinalized Whether competition is finalized
     * @return isCancelled Whether competition is cancelled
     * @return expirationTime Expiration time for H2H
     * @return proposer Proposer address for H2H
     * @return buffer Buffer period for H2H
     * @return duration Competition duration for H2H
     * @return title Custom title for the competition
     * @return initialPrizePool Initial prize pool (historical, before finalization)
     * @return initialSponsorshipPool Initial sponsorship pool (historical, before finalization)
     */
    function getCompetitionData(
        uint256 competitionId
    )
        external
        view
        returns (
            bool isHeadToHead,
            bool isProtected,
            uint8 status,
            address market,
            uint256 startTime,
            uint256 endTime,
            uint256 buyInAmount,
            address buyInToken,
            uint256 collateralAmount,
            uint256 prizePool,
            uint256 platformFeePool,
            uint256 sponsorshipPool,
            uint256 minParticipants,
            uint256 maxParticipants,
            address winner,
            bool isFinalized,
            bool isCancelled,
            uint256 expirationTime,
            address proposer,
            uint256 buffer,
            uint256 duration,
            bytes32 title,
            uint256 initialPrizePool,
            uint256 initialSponsorshipPool
        )
    {
        CompetitionDetails storage comp = competitions[competitionId];
        return (
            comp.isHeadToHead,
            comp.isProtected,
            uint8(comp.status),
            comp.market,
            comp.startTime,
            comp.endTime,
            comp.buyInAmount,
            comp.buyInToken,
            comp.collateralAmount,
            comp.prizePool,
            comp.platformFeePool,
            comp.sponsorshipPool,
            comp.minParticipants,
            comp.maxParticipants,
            comp.winner,
            comp.isFinalized,
            comp.isCancelled,
            comp.expirationTime,
            comp.proposer,
            comp.buffer,
            comp.duration,
            competitionTitles[competitionId],
            comp.initialPrizePool,
            comp.initialSponsorshipPool
        );
    }

    /**
     * @notice Gets multi-winner configuration for a competition
     * @param _competitionId Competition ID to query
     * @return numWinners Number of winners configured (1-3)
     * @return prizeShares Original prize shares in basis points
     * @return winners Array of winner addresses
     * @return participantCount Number of participants (for calculating adjusted shares off-chain)
     */
    function getMultiWinnerInfo(
        uint256 _competitionId
    )
        external
        view
        returns (
            uint8 numWinners,
            uint16[3] memory prizeShares,
            address[3] memory winners,
            uint256 participantCount
        )
    {
        CompetitionDetails storage comp = competitions[_competitionId];
        return (
            comp.numWinners,
            comp.prizeShares,
            comp.winners,
            comp.participantCount
        );
    }

    /**
     * @notice Gets sponsor information for a competition
     * @dev This is kept for admin functionality - needed by CompetitionAdmin
     * @param _competitionId Competition ID to query
     * @param _sponsor Sponsor address to query
     * @return sponsoredAmount Sponsored amount by this sponsor
     */
    function getSponsorInfo(
        uint256 _competitionId,
        address _sponsor
    ) external view returns (uint256 sponsoredAmount) {
        CompetitionDetails storage comp = competitions[_competitionId];
        return comp.sponsors[_sponsor];
    }

    // ============ EXTERNAL FUNCTIONS - TRADER CONTRACT INTERFACE ============

    /**
     * @notice Notifies the hub that a trade was executed by a trader contract
     * @param _competitionId Competition ID
     * @param _trader Trader address
     * @param _traderContract Trader contract address
     * @param _orderKey GMX order key
     * @param _sizeDeltaUsd Position size in USD (30 decimals)
     */
    function notifyTrade(
        uint256 _competitionId,
        address _trader,
        address _traderContract,
        bytes32 _orderKey,
        uint256 _sizeDeltaUsd
    ) external {
        if (msg.sender != _traderContract)
            revert StimpakErrors.CallerNotTraderContract();
        if (
            competitions[_competitionId].traderContracts[_trader] !=
            _traderContract
        ) revert StimpakErrors.InvalidTraderContract();
        if (!competitions[_competitionId].participants[_trader])
            revert StimpakErrors.NotParticipant();

        emit TradeExecuted(
            _competitionId,
            _trader,
            _traderContract,
            _orderKey,
            _sizeDeltaUsd
        );
    }

    /**
     * @notice Allows a sponsor to claim their refund if competition is cancelled or no contest
     * @param _competitionId Competition ID
     * @dev For Cancelled: full refund (gross amount). For NoContest: platform fee retained (net amount)
     */
    function claimSponsorship(uint256 _competitionId) external nonReentrant {
        CompetitionDetails storage comp = competitions[_competitionId];
        if (
            comp.status != CompetitionStatus.Cancelled &&
            comp.status != CompetitionStatus.NoContest
        ) revert StimpakErrors.NotCancelledOrNoContest();

        uint256 grossAmount = comp.sponsors[msg.sender];
        if (grossAmount == 0) revert StimpakErrors.NoSponsorshipFound();

        uint256 feePaid = comp.sponsorFees[msg.sender];
        uint256 netAmount = 0;
        if (grossAmount > feePaid) {
            netAmount = grossAmount - feePaid;
        }

        uint256 refundAmount;

        if (comp.status == CompetitionStatus.Cancelled) {
            // Full refund - reduce both pools
            if (comp.sponsorshipPool >= netAmount) {
                comp.sponsorshipPool -= netAmount;
            } else {
                comp.sponsorshipPool = 0;
            }
            if (comp.platformFeePool >= feePaid) {
                comp.platformFeePool -= feePaid;
            } else {
                comp.platformFeePool = 0;
            }
            refundAmount = grossAmount;
        } else {
            // NoContest - platform keeps fee, only reduce sponsorship pool
            if (comp.sponsorshipPool >= netAmount) {
                comp.sponsorshipPool -= netAmount;
            } else {
                comp.sponsorshipPool = 0;
            }
            refundAmount = netAmount;
        }

        // Clear sponsor data
        comp.sponsors[msg.sender] = 0;
        comp.sponsorFees[msg.sender] = 0;

        // Transfer refund
        if (refundAmount > 0) {
            IERC20(comp.buyInToken).safeTransfer(msg.sender, refundAmount);
        }

        emit SponsorshipRefunded(_competitionId, msg.sender, refundAmount);
    }

    /**
     * @notice Allows users to withdraw their collateral at any time
     * @dev Users remain in the competition but withdraw available collateral
     * @param _competitionId Competition ID to withdraw from
     * @param _amount Amount to withdraw (0 = withdraw all available)
     */
    function withdrawCollateral(
        uint256 _competitionId,
        uint256 _amount
    ) external nonReentrant {
        CompetitionDetails storage comp = competitions[_competitionId];
        if (!comp.participants[msg.sender])
            revert StimpakErrors.NotParticipant();

        address traderContract = comp.traderContracts[msg.sender];
        uint256 totalWithdrawn;

        if (traderContract != address(0)) {
            // Trader contract exists - collateral is in trader, withdraw directly to user
            totalWithdrawn = ITrader(traderContract).withdrawCollateralToTrader(
                    _amount
                );
        } else {
            // No trader contract - collateral is in hub
            uint256 collateralAmount = comp.collateralDeposits[msg.sender];
            if (collateralAmount > 0) {
                uint256 withdrawalAmount;
                if (_amount == 0) {
                    // Withdraw all
                    withdrawalAmount = collateralAmount;
                } else {
                    // Withdraw specific amount
                    if (_amount > collateralAmount)
                        revert StimpakErrors.ExceedsAvailableCollateral();
                    withdrawalAmount = _amount;
                }

                // Update collateral tracking
                comp.collateralDeposits[msg.sender] -= withdrawalAmount;
                comp.totalCollateralDeposited -= withdrawalAmount;

                // Transfer from hub to user
                IERC20(settings.usdc()).safeTransfer(
                    msg.sender,
                    withdrawalAmount
                );
                totalWithdrawn = withdrawalAmount;
            }
        }

        if (totalWithdrawn > 0) {
            emit CollateralWithdrawn(
                _competitionId,
                msg.sender,
                totalWithdrawn
            );
        }
    }

    /**
     * @notice Allows participants to withdraw their refund from a no contest competition
     * @param _competitionId Competition ID to withdraw from
     */
    function withdrawNoContestRefund(
        uint256 _competitionId
    ) external nonReentrant {
        CompetitionDetails storage comp = competitions[_competitionId];
        if (comp.status != CompetitionStatus.NoContest)
            revert StimpakErrors.NotNoContest();
        if (!comp.participants[msg.sender])
            revert StimpakErrors.NotParticipant();
        if (hasWithdrawnNoContest[_competitionId][msg.sender])
            revert StimpakErrors.AlreadyWithdrawn();

        // Mark as withdrawn
        hasWithdrawnNoContest[_competitionId][msg.sender] = true;

        // Calculate refund amount (pro-rata share of prize pool)
        // We use prizePool instead of (buyIn - platformFee) because platformFeePool
        // might contain sponsor/title fees which shouldn't be deducted from participants
        uint256 refundAmount = comp.participantCount > 0
            ? comp.prizePool / comp.participantCount
            : 0;

        // Collect collateral from both possible locations
        uint256 collateralAmount;
        address traderContract = comp.traderContracts[msg.sender];

        // First, check if collateral is still in the hub
        uint256 hubCollateral = comp.collateralDeposits[msg.sender];
        if (hubCollateral > 0) {
            collateralAmount += hubCollateral;
            _clearCollateralDeposit(_competitionId, msg.sender);
        }

        // Then, check if there's additional collateral in the trader contract
        // NOTE: withdrawCollateralToTrader already transfers to msg.sender, just track amount
        if (traderContract != address(0)) {
            try ITrader(traderContract).withdrawCollateralToTrader(0) returns (
                uint256 withdrawn
            ) {
                collateralAmount += withdrawn; // Just track the amount, transfer already happened
            } catch {
                // Trader contract withdrawal failed, but we already got hub collateral above
                // This is fine - just means no additional collateral in trader contract
            }
        }

        // Transfer refund amount from prize pool
        if (refundAmount > 0) {
            IERC20(comp.buyInToken).safeTransfer(msg.sender, refundAmount);
        }

        // Transfer collateral ONLY from hub (trader contract already transferred directly)
        if (hubCollateral > 0) {
            IERC20(settings.usdc()).safeTransfer(msg.sender, hubCollateral);
        }

        emit NoContestRefundClaimed(
            _competitionId,
            msg.sender,
            refundAmount,
            collateralAmount
        );
    }

    // ============ VIEW FUNCTIONS - PARTICIPANT MANAGEMENT ============

    function getParticipantListLength(
        uint256 competitionId
    ) external view returns (uint256) {
        return participantLists[competitionId].length();
    }

    /**
     * @notice Gets a participant address by index
     * @param competitionId Competition ID to query
     * @param index Index of the participant
     * @return The participant address at the given index
     */
    function getParticipantAtIndex(
        uint256 competitionId,
        uint256 index
    ) external view returns (address) {
        return participantLists[competitionId].at(index);
    }

    /**
     * @notice Gets the effective status of a competition
     * @param _competitionId Competition ID
     * @return Effective status as uint8
     */
    function getEffectiveStatus(
        uint256 _competitionId
    ) public view returns (uint8) {
        CompetitionDetails storage comp = competitions[_competitionId];
        uint8 status = uint8(comp.status);

        // Terminal states - return immediately
        if (status >= uint8(CompetitionStatus.Finalized)) return status;

        // Registration -> check time progression
        if (status == uint8(CompetitionStatus.RegistrationOpen)) {
            if (block.timestamp >= comp.startTime) {
                // Not enough participants = Elapsed
                if (comp.participantCount < comp.minParticipants) {
                    return uint8(CompetitionStatus.Elapsed);
                }
                // Enough participants - check if also past endTime
                if (block.timestamp > comp.endTime) {
                    return uint8(CompetitionStatus.Ended);
                }
                // Between startTime and endTime with enough participants = Active
                return uint8(CompetitionStatus.Active);
            }
            return status;
        }

        // Active -> Ended if past endTime
        if (status == uint8(CompetitionStatus.Active)) {
            return
                block.timestamp > comp.endTime
                    ? uint8(CompetitionStatus.Ended)
                    : status;
        }

        // Pending (H2H) -> Elapsed if past expiration
        if (status == uint8(CompetitionStatus.Pending)) {
            return
                block.timestamp > comp.expirationTime
                    ? uint8(CompetitionStatus.Elapsed)
                    : status;
        }

        return status;
    }

    /**
     * @notice Gets participant collateral information for a specific competition
     * @param _competitionId Competition ID
     * @param _participant Participant address
     * @return collateralInHub Amount of collateral held in the hub for this participant
     * @return collateralInTrader Amount of collateral available in trader contract (if deployed)
     * @return tradingContract Address of participant's trading contract (address(0) if not deployed)
     * @return totalCollateral Total collateral for this participant (hub + trader)
     */
    function getParticipantCollateralInfo(
        uint256 _competitionId,
        address _participant
    )
        external
        view
        returns (
            uint256 collateralInHub,
            uint256 collateralInTrader,
            address tradingContract,
            uint256 totalCollateral
        )
    {
        CompetitionDetails storage comp = competitions[_competitionId];
        if (!comp.participants[_participant])
            revert StimpakErrors.NotParticipant();

        // Get collateral in hub
        collateralInHub = comp.collateralDeposits[_participant];

        // Get trading contract address
        tradingContract = comp.traderContracts[_participant];

        // Get collateral in trader contract if it exists
        if (tradingContract != address(0)) {
            try ITrader(tradingContract).availableAmount() returns (
                uint256 amount
            ) {
                collateralInTrader = amount;
            } catch {
                collateralInTrader = 0;
            }
        } else {
            collateralInTrader = 0;
        }

        // Calculate total collateral
        totalCollateral = collateralInHub + collateralInTrader;
    }
}
