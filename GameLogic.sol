// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";
import "@openzeppelin/contracts-upgradeable/access/OwnableUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/utils/ReentrancyGuardUpgradeable.sol";
import "@openzeppelin/contracts/utils/cryptography/ECDSA.sol";
import "./interfaces/ISettings.sol";
import "./interfaces/ICompetitionHub.sol";
import "./library/StimpakErrors.sol";

/**
 * @title GameLogic
 * @dev Handles game logic for different competition types (H2H and Deathmatch)
 * Storage remains in CompetitionHub, this contract only contains logic
 */
contract GameLogic is
    Initializable,
    OwnableUpgradeable,
    UUPSUpgradeable,
    ReentrancyGuardUpgradeable
{
    using ECDSA for bytes32;

    // ============ STATE VARIABLES ============

    ISettings public settings;
    ICompetitionHub public competitionHub;

    // EIP-712 Domain
    bytes32 private constant EIP712_DOMAIN_TYPEHASH =
        keccak256(
            "EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)"
        );

    // EIP-712 Message Types
    bytes32 private constant ACCEPT_H2H_TYPEHASH =
        keccak256(
            "AcceptH2H(address user,uint256 competitionId,uint256 nonce,uint256 expiration)"
        );

    bytes32 private constant JOIN_COMPETITION_TYPEHASH =
        keccak256(
            "JoinCompetition(address user,uint256 competitionId,uint256 nonce,uint256 expiration)"
        );

    bytes32 private constant FINALIZE_COMPETITION_TYPEHASH =
        keccak256(
            "FinalizeCompetition(uint256 competitionId,address[3] winners,uint256 nonce,uint256 expiration)"
        );

    bytes32 private DOMAIN_SEPARATOR;

    // Nonce tracking for signature replay protection
    mapping(address => uint256) public nonces;

    // ============ EVENTS ============

    event CompetitionProposed(
        uint256 indexed competitionId,
        address indexed proposer
    );
    event CompetitionAccepted(
        uint256 indexed competitionId,
        address indexed acceptor
    );
    event CompetitionJoined(
        uint256 indexed competitionId,
        address indexed participant
    );
    event DeathmatchCreated(
        uint256 indexed competitionId,
        address indexed creator
    );
    event TradeInitialized(
        uint256 indexed competitionId,
        address indexed participant,
        bool isLong,
        uint256 size,
        uint256 triggerPrice,
        bool isStopOrder
    );

    // ============ MODIFIERS ============

    modifier onlyCompetitionHub() {
        if (msg.sender != address(competitionHub))
            revert StimpakErrors.OnlyCompetitionHub();
        _;
    }

    modifier onlyCompetitionHubOrValidTrader() {
        bool isCompetitionHub = msg.sender == address(competitionHub);
        bool isValidTrader = false;

        if (!isCompetitionHub) {
            // Use efficient lookup instead of expensive loops
            isValidTrader = competitionHub.isValidTraderContract(msg.sender);
        }

        if (!isCompetitionHub && !isValidTrader)
            revert StimpakErrors.OnlyCompetitionHubOrTrader();
        _;
    }

    // ============ INITIALIZER ============

    /// @custom:oz-upgrades-unsafe-allow constructor
    constructor() {
        _disableInitializers();
    }

    function initialize(
        address _settings,
        address _competitionHub
    ) public initializer {
        __Ownable_init_unchained(msg.sender);
        __UUPSUpgradeable_init_unchained();
        __ReentrancyGuard_init_unchained();

        if (_settings == address(0))
            revert StimpakErrors.InvalidSettingsAddress();
        if (_competitionHub == address(0))
            revert StimpakErrors.InvalidCompetitionHubAddress();

        settings = ISettings(_settings);
        competitionHub = ICompetitionHub(_competitionHub);

        // Initialize EIP-712 domain
        DOMAIN_SEPARATOR = keccak256(
            abi.encode(
                EIP712_DOMAIN_TYPEHASH,
                keccak256(bytes("StimpakDuels")),
                keccak256(bytes("1")),
                block.chainid,
                address(this)
            )
        );
    }

    function _authorizeUpgrade(
        address newImplementation
    ) internal override onlyOwner {}

    // ============ EXTERNAL FUNCTIONS - GAME LOGIC HANDLERS ============

    /**
     * @dev Handles H2H competition proposal logic
     * Called by CompetitionHub with validated parameters
     */
    function handleProposeH2H(
        address _proposer,
        uint256 _competitionId,
        address _market,
        uint256 _collateralAmount,
        uint256 _buyInAmount,
        address _buyInToken,
        uint256 _duration,
        uint256 _buffer,
        uint256 _expirationDuration
    ) external onlyCompetitionHub nonReentrant {
        // Validate parameters against minimums
        if (_collateralAmount < settings.minCollateralAmount())
            revert StimpakErrors.CollateralBelowMinimum();
        uint256 minBuyIn = settings.minBuyInAmounts(_buyInToken);
        if (_buyInAmount < minBuyIn) revert StimpakErrors.BuyInBelowMinimum();
        if (!settings.acceptedTradingMarkets(_market))
            revert StimpakErrors.MarketNotAccepted();
        if (!settings.acceptedBuyInTokens(_buyInToken))
            revert StimpakErrors.BuyInTokenNotAccepted();
        if (_duration < settings.minCompetitionDuration())
            revert StimpakErrors.DurationBelowMinimum();
        if (_duration > settings.maxCompetitionDuration())
            revert StimpakErrors.DurationAboveMaximum();
        if (
            _buffer < settings.minH2HBuffer() ||
            _buffer > settings.maxH2HBuffer()
        ) revert StimpakErrors.BufferOutOfRange();
        if (_expirationDuration < settings.minH2HExpiry())
            revert StimpakErrors.ExpiryTooShort();
        if (_expirationDuration > settings.maxH2HExpiry())
            revert StimpakErrors.ExpiryTooLong();

        emit CompetitionProposed(_competitionId, _proposer);
    }

    /**
     * @dev Handles H2H competition acceptance logic
     * Called by CompetitionHub with validated parameters
     */
    function handleAcceptH2H(
        address _acceptor,
        uint256 _competitionId,
        uint256 _expiration,
        bytes memory _signature
    ) external onlyCompetitionHub nonReentrant returns (uint256 newNonce) {
        // Verify signature with current nonce
        if (block.timestamp > _expiration)
            revert StimpakErrors.SignatureExpired();
        uint256 currentNonce = nonces[_acceptor];
        bytes32 messageHash = _hashAcceptH2H(
            _acceptor,
            _competitionId,
            currentNonce,
            _expiration
        );
        if (!_verifySignature(messageHash, _signature))
            revert StimpakErrors.InvalidSignature();

        // Increment nonce atomically
        nonces[_acceptor]++;
        newNonce = nonces[_acceptor];

        emit CompetitionAccepted(_competitionId, _acceptor);
        return newNonce;
    }

    /**
     * @dev Handles deathmatch competition creation logic
     * Called by CompetitionHub with validated parameters
     */
    function handleCreateDeathmatch(
        address _creator,
        uint256 _competitionId,
        address _market,
        uint256 _collateralAmount,
        uint256 _startTime,
        uint256 _endTime,
        uint256 _buyInAmount,
        address _buyInToken,
        uint256 _minParticipants,
        uint256 _maxParticipants
    ) external onlyCompetitionHub nonReentrant {
        // Validate parameters against minimums
        if (_collateralAmount < settings.minCollateralAmount())
            revert StimpakErrors.CollateralBelowMinimum();
        uint256 minBuyIn = settings.minBuyInAmounts(_buyInToken);
        if (_buyInAmount < minBuyIn) revert StimpakErrors.BuyInBelowMinimum();
        if (_minParticipants < settings.minParticipants())
            revert StimpakErrors.MinParticipantsBelowMinimum();
        if (_maxParticipants < _minParticipants)
            revert StimpakErrors.MaxParticipantsBelowMin();
        if (_endTime <= _startTime)
            revert StimpakErrors.EndTimeBeforeStartTime();
        if ((_endTime - _startTime) < settings.minCompetitionDuration())
            revert StimpakErrors.DurationBelowMinimum();
        if ((_endTime - _startTime) > settings.maxCompetitionDuration())
            revert StimpakErrors.DurationAboveMaximum();
        if (!settings.acceptedTradingMarkets(_market))
            revert StimpakErrors.MarketNotAccepted();
        if (!settings.acceptedBuyInTokens(_buyInToken))
            revert StimpakErrors.BuyInTokenNotAccepted();

        // Additional validation for start time
        if (_startTime < block.timestamp)
            revert StimpakErrors.StartTimeInPast();

        emit DeathmatchCreated(_competitionId, _creator);
    }

    /**
     * @dev Handles competition joining logic
     * Called by CompetitionHub with validated parameters
     */
    function handleJoinCompetition(
        address _participant,
        uint256 _competitionId,
        uint256 _expiration,
        bytes memory _signature
    ) external onlyCompetitionHub nonReentrant returns (uint256 newNonce) {
        // Verify signature with current nonce
        if (block.timestamp > _expiration)
            revert StimpakErrors.SignatureExpired();
        uint256 currentNonce = nonces[_participant];
        bytes32 messageHash = _hashJoinCompetition(
            _participant,
            _competitionId,
            currentNonce,
            _expiration
        );
        if (!_verifySignature(messageHash, _signature))
            revert StimpakErrors.InvalidSignature();

        // Increment nonce atomically
        nonces[_participant]++;
        newNonce = nonces[_participant];

        emit CompetitionJoined(_competitionId, _participant);
        return newNonce;
    }

    /**
     * @dev Handles trade initialization logic
     * Called by CompetitionHub with validated parameters
     */
    function handleInitTrade(
        address _participant,
        uint256 _competitionId,
        uint256 _collateralAmountUsdc,
        uint256 _acceptablePrice,
        uint256 _size,
        uint256 _collateral,
        bool _isLong,
        uint256 _triggerPrice,
        bool _isStopOrder
    ) external onlyCompetitionHub nonReentrant {
        // Validate trade parameters
        if (_collateralAmountUsdc == 0)
            revert StimpakErrors.CollateralAmountZero();
        if (_size == 0) revert StimpakErrors.SizeZero();
        if (_collateral == 0) revert StimpakErrors.CollateralZero();
        if (_acceptablePrice == 0)
            revert StimpakErrors.InvalidAcceptablePrice();

        // Stop orders require a trigger price
        if (_isStopOrder && _triggerPrice == 0)
            revert StimpakErrors.StopOrderRequiresTriggerPrice();

        emit TradeInitialized(
            _competitionId,
            _participant,
            _isLong,
            _size,
            _triggerPrice,
            _isStopOrder
        );
    }

    // ============ EXTERNAL FUNCTIONS - VALIDATION ============

    /**
     * @dev Validates competition parameters for H2H competitions
     */
    function validateH2HParameters(
        address _market,
        uint256 _collateralAmount,
        uint256 _buyInAmount,
        address _buyInToken
    ) external view returns (bool) {
        uint256 minBuyIn = settings.minBuyInAmounts(_buyInToken);
        return (_collateralAmount >= settings.minCollateralAmount() &&
            _buyInAmount >= minBuyIn &&
            settings.acceptedTradingMarkets(_market) &&
            settings.acceptedBuyInTokens(_buyInToken));
    }

    /**
     * @dev Validates competition parameters for Deathmatch competitions
     */
    function validateDeathmatchParameters(
        address _market,
        uint256 _collateralAmount,
        uint256 _startTime,
        uint256 _endTime,
        uint256 _buyInAmount,
        address _buyInToken,
        uint256 _minParticipants,
        uint256 _maxParticipants
    ) external view returns (bool) {
        uint256 minBuyIn = settings.minBuyInAmounts(_buyInToken);
        return (_collateralAmount >= settings.minCollateralAmount() &&
            _buyInAmount >= minBuyIn &&
            _minParticipants >= settings.minParticipants() &&
            _maxParticipants >= _minParticipants &&
            _endTime > _startTime &&
            (_endTime - _startTime) >= settings.minCompetitionDuration() &&
            _startTime >= block.timestamp &&
            settings.acceptedTradingMarkets(_market) &&
            settings.acceptedBuyInTokens(_buyInToken));
    }

    // ============ INTERNAL FUNCTIONS - EIP-712 HASH FUNCTIONS ============

    function _hashAcceptH2H(
        address user,
        uint256 competitionId,
        uint256 nonce,
        uint256 expiration
    ) internal pure returns (bytes32) {
        return
            keccak256(
                abi.encode(
                    ACCEPT_H2H_TYPEHASH,
                    user,
                    competitionId,
                    nonce,
                    expiration
                )
            );
    }

    function _hashJoinCompetition(
        address user,
        uint256 competitionId,
        uint256 nonce,
        uint256 expiration
    ) internal pure returns (bytes32) {
        return
            keccak256(
                abi.encode(
                    JOIN_COMPETITION_TYPEHASH,
                    user,
                    competitionId,
                    nonce,
                    expiration
                )
            );
    }

    function _hashFinalizeCompetition(
        uint256 competitionId,
        address[3] memory winners,
        uint256 nonce,
        uint256 expiration
    ) internal pure returns (bytes32) {
        // Per EIP-712, arrays must be encoded as keccak256 hash of their concatenated encodings
        bytes32 winnersHash = keccak256(
            abi.encode(winners[0], winners[1], winners[2])
        );
        return
            keccak256(
                abi.encode(
                    FINALIZE_COMPETITION_TYPEHASH,
                    competitionId,
                    winnersHash,
                    nonce,
                    expiration
                )
            );
    }

    function _verifySignature(
        bytes32 messageHash,
        bytes memory signature
    ) internal view returns (bool) {
        bytes32 typedDataHash = keccak256(
            abi.encodePacked("\x19\x01", DOMAIN_SEPARATOR, messageHash)
        );

        address signer = typedDataHash.recover(signature);
        return signer == settings.backendSigner();
    }

    /**
     * @dev Verifies signature and returns the signer address
     * Ensures the signer is the authorized backend signer
     */
    function _verifySignatureAndGetSigner(
        bytes32 messageHash,
        bytes memory signature
    ) internal view returns (address) {
        bytes32 typedDataHash = keccak256(
            abi.encodePacked("\x19\x01", DOMAIN_SEPARATOR, messageHash)
        );

        address signer = typedDataHash.recover(signature);
        require(signer == settings.backendSigner(), "Invalid signer");
        return signer;
    }

    // ============ EXTERNAL FUNCTIONS - OWNER ONLY ============

    /**
     * @dev Updates the settings contract address
     * Only callable by owner
     */
    function updateSettings(address _settings) external onlyOwner {
        require(_settings != address(0), "Invalid settings address");
        settings = ISettings(_settings);
    }

    /**
     * @dev Updates the competition hub contract address
     * Only callable by owner
     */
    function updateCompetitionHub(address _competitionHub) external onlyOwner {
        require(
            _competitionHub != address(0),
            "Invalid competition hub address"
        );
        competitionHub = ICompetitionHub(_competitionHub);
    }

    /**
     * @dev Updates the EIP-712 domain separator (in case of chain ID change)
     * Only callable by owner
     */
    function updateDomainSeparator() external onlyOwner {
        DOMAIN_SEPARATOR = keccak256(
            abi.encode(
                EIP712_DOMAIN_TYPEHASH,
                keccak256(bytes("StimpakDuels")),
                keccak256(bytes("1")),
                block.chainid,
                address(this)
            )
        );
    }

    /**
     * @dev Handles competition finalization logic
     * Called by CompetitionHub with validated parameters
     * Uses backend signer's nonce for signature verification regardless of caller
     * @param _competitionId Competition ID
     * @param _winners Array of winner addresses [1st, 2nd, 3rd]
     * @param _expiration Signature expiration timestamp
     * @param _signature EIP-712 signature from backend
     */
    function handleFinalizeCompetition(
        uint256 _competitionId,
        address[3] memory _winners,
        uint256 _expiration,
        bytes memory _signature
    ) external onlyCompetitionHub nonReentrant returns (uint256 newNonce) {
        require(block.timestamp <= _expiration, "Signature expired");

        // Use backend signer's nonce for signature verification
        address backendSigner = settings.backendSigner();
        uint256 currentNonce = nonces[backendSigner];

        bytes32 messageHash = _hashFinalizeCompetition(
            _competitionId,
            _winners,
            currentNonce,
            _expiration
        );

        // Verify signature and ensure it was signed by the backend signer
        address actualSigner = _verifySignatureAndGetSigner(
            messageHash,
            _signature
        );

        // Increment the signer's nonce atomically
        nonces[actualSigner]++;
        newNonce = nonces[actualSigner];

        return newNonce;
    }

    // ============ VIEW FUNCTIONS ============

    /**
     * @dev Gets current nonce for a user
     */
    function getNonce(address user) external view returns (uint256) {
        return nonces[user];
    }

    /**
     * @dev Increments nonce for a user - callable by CompetitionHub, valid trader contracts, or the user themselves
     */
    function incrementNonce(address user) external returns (uint256 newNonce) {
        bool isAuthorized = msg.sender == user ||
            msg.sender == address(competitionHub) ||
            competitionHub.isValidTraderContract(msg.sender);

        require(isAuthorized, "Not authorized");

        nonces[user]++;
        newNonce = nonces[user];
        return newNonce;
    }

    /**
     * @dev Increments nonce for a user - callable by valid trader contracts with competition ID
     * @param user The user whose nonce to increment
     * @param competitionId The competition ID to validate against
     */
    function incrementNonceFromTrader(
        address user,
        uint256 competitionId
    ) external returns (uint256 newNonce) {
        // Verify that msg.sender is the trader contract for this user in this competition
        address expectedTrader = competitionHub.getTraderContract(
            competitionId,
            user
        );
        require(
            msg.sender == expectedTrader,
            "Only valid trader contract can call this"
        );

        nonces[user]++;
        newNonce = nonces[user];
        return newNonce;
    }

    /**
     * @notice Validates that a title doesn't exceed 30 characters
     * @param _title The title to validate (bytes32)
     * @return bool True if title is valid length
     */
    function validateTitleLength(bytes32 _title) external pure returns (bool) {
        // Convert bytes32 to string and check length
        bytes memory titleBytes = new bytes(32);
        uint256 length;

        for (uint256 i; i < 32; i++) {
            if (_title[i] != 0) {
                titleBytes[length] = _title[i];
                length++;
            } else {
                break;
            }
        }

        return length <= 30;
    }

    /**
     * @notice Validates multi-winner parameters
     * @param _numWinners Number of winners (1-3)
     * @param _prizeShares Prize shares in basis points [1st, 2nd, 3rd]
     */
    function validateMultiWinnerParams(
        uint8 _numWinners,
        uint16[3] memory _prizeShares
    ) external pure {
        if (_numWinners == 0 || _numWinners > 3)
            revert StimpakErrors.InvalidWinnerCount();

        // Sum up prize shares for active winner positions
        uint256 totalShares;
        for (uint8 i = 0; i < _numWinners; i++) {
            if (_prizeShares[i] == 0) revert StimpakErrors.InvalidPrizeShares();
            totalShares += _prizeShares[i];
        }

        // Ensure total is 10000 (100%)
        if (totalShares != 10000) revert StimpakErrors.InvalidPrizeShares();

        // Ensure unused positions are zero
        for (uint8 i = _numWinners; i < 3; i++) {
            if (_prizeShares[i] != 0) revert StimpakErrors.InvalidPrizeShares();
        }
    }

    /**
     * @notice Calculates adjusted prize shares when participants < numWinners
     * @param _numWinners Original number of winners
     * @param _prizeShares Original prize shares
     * @param _participantCount Actual participant count
     * @return adjustedShares Adjusted prize shares
     * @return actualWinners Actual number of winners
     */
    function calculateAdjustedPrizeShares(
        uint8 _numWinners,
        uint16[3] memory _prizeShares,
        uint256 _participantCount
    )
        external
        pure
        returns (uint16[3] memory adjustedShares, uint8 actualWinners)
    {
        actualWinners = _participantCount < _numWinners
            ? uint8(_participantCount)
            : _numWinners;

        if (actualWinners == 0) {
            return (adjustedShares, 0);
        }

        if (actualWinners == _numWinners) {
            return (_prizeShares, _numWinners);
        }

        // Calculate sum of shares for active winners
        uint256 activeSharesSum;
        for (uint8 i = 0; i < actualWinners; i++) {
            activeSharesSum += _prizeShares[i];
        }

        // Calculate extra shares from eliminated positions
        uint256 extraShares = 10000 - activeSharesSum;

        // Distribute extra shares proportionally to active winners
        uint256 distributed;
        for (uint8 i = 0; i < actualWinners; i++) {
            if (i == actualWinners - 1) {
                adjustedShares[i] = uint16(
                    _prizeShares[i] + (extraShares - distributed)
                );
            } else {
                uint256 bonus = (extraShares * _prizeShares[i]) /
                    activeSharesSum;
                adjustedShares[i] = uint16(_prizeShares[i] + bonus);
                distributed += bonus;
            }
        }

        return (adjustedShares, actualWinners);
    }
}
