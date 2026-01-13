// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

interface IGameLogic {
    /**
     * @dev Handles H2H competition proposal logic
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
    ) external;

    /**
     * @dev Handles H2H competition acceptance logic
     */
    function handleAcceptH2H(
        address _acceptor,
        uint256 _competitionId,
        uint256 _expiration,
        bytes memory _signature
    ) external returns (uint256 newNonce);

    /**
     * @dev Handles deathmatch competition creation logic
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
    ) external;

    /**
     * @dev Handles competition joining logic
     */
    function handleJoinCompetition(
        address _participant,
        uint256 _competitionId,
        uint256 _expiration,
        bytes memory _signature
    ) external returns (uint256 newNonce);

    /**
     * @dev Handles trade initialization logic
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
    ) external;

    /**
     * @dev Validates competition parameters for H2H competitions
     */
    function validateH2HParameters(
        address _market,
        uint256 _collateralAmount,
        uint256 _buyInAmount,
        address _buyInToken
    ) external view returns (bool);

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
    ) external view returns (bool);

    /**
     * @dev Handles editing a deathmatch competition
     */
    function handleEditDeathmatch(
        address _user,
        uint256 _competitionId,
        address _market,
        uint256 _collateralAmount,
        uint256 _startTime,
        uint256 _endTime,
        uint256 _buyInAmount,
        address _buyInToken,
        uint256 _minParticipants,
        uint256 _maxParticipants
    ) external view;

    /**
     * @dev Handles editing a H2H competition
     */
    function handleEditH2H(
        address _user,
        uint256 _competitionId,
        address _market,
        uint256 _collateralAmount,
        uint256 _buyInAmount,
        address _buyInToken,
        uint256 _buffer,
        uint256 _duration
    ) external view;

    /**
     * @dev Handles competition finalization logic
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
    ) external returns (uint256 newNonce);

    /**
     * @dev Gets current nonce for a user
     */
    function getNonce(address user) external view returns (uint256);

    /**
     * @dev Increments nonce for a user - only callable by CompetitionHub
     */
    function incrementNonce(address user) external returns (uint256 newNonce);

    /**
     * @dev Increments nonce for a user - callable by valid trader contracts with competition ID
     * @param user The user whose nonce to increment
     * @param competitionId The competition ID to validate against
     */
    function incrementNonceFromTrader(
        address user,
        uint256 competitionId
    ) external returns (uint256 newNonce);

    /**
     * @dev Validates that a title doesn't exceed 30 characters
     */
    function validateTitleLength(bytes32 _title) external pure returns (bool);

    /**
     * @dev Validates multi-winner parameters
     */
    function validateMultiWinnerParams(
        uint8 _numWinners,
        uint16[3] memory _prizeShares
    ) external pure;

    /**
     * @dev Calculates adjusted prize shares when participants < numWinners
     */
    function calculateAdjustedPrizeShares(
        uint8 _numWinners,
        uint16[3] memory _prizeShares,
        uint256 _participantCount
    )
        external
        pure
        returns (uint16[3] memory adjustedShares, uint8 actualWinners);
}
