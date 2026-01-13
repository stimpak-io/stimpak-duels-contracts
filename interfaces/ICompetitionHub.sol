// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

interface ICompetitionHub {
    /**
     * @notice Competition status enum
     */
    enum CompetitionStatus {
        Pending, // 0: H2H waiting for acceptance
        RegistrationOpen, // 1: Deathmatch open for registration
        Active, // 2: Competition is active and trading
        Ended, // 3: Competition ended, waiting for finalization
        Finalized, // 4: Competition finalized with winner
        Cancelled, // 5: Competition cancelled
        Elapsed, // 6: For competitions that elapse without participants
        NoContest // 7: No one traded, participants can withdraw buy-in minus platform fee
    }

    /**
     * @notice Participant data structure
     */
    struct ParticipantData {
        address userAddress;
        address tradingContractAddress;
        uint256 collateralAmount; // Total collateral (for backward compatibility)
        uint256 collateralInHub; // Collateral held in the hub
        uint256 collateralInTrader; // Collateral available in trading contract
    }

    /**
     * @dev Gets the trader contract address for a specific competition and participant
     * @param competitionId The competition ID
     * @param participant The participant address
     * @return The trader contract address (address(0) if not found)
     */
    function getTraderContract(
        uint256 competitionId,
        address participant
    ) external view returns (address);

    /**
     * @dev Gets competition struct data for Reader contract
     * @param competitionId The competition ID
     * @return isHeadToHead Whether it's head-to-head
     * @return isProtected Whether the competition requires signature to join
     * @return status Competition status
     * @return market Market address
     * @return startTime Start time
     * @return endTime End time
     * @return buyInAmount Buy-in amount
     * @return buyInToken Buy-in token
     * @return collateralAmount Collateral amount
     * @return prizePool Prize pool (participant buy-ins only)
     * @return platformFeePool Platform fee pool
     * @return sponsorshipPool Sponsorship pool (sponsored funds)
     * @return minParticipants Min participants
     * @return maxParticipants Max participants
     * @return winner Winner address
     * @return isFinalized Is finalized
     * @return isCancelled Is cancelled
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
        );

    /**
     * @dev Gets the current competition ID counter
     * @return The current competition ID counter
     */
    function competitionIdCounter() external view returns (uint256);

    /**
     * @dev Gets the game logic contract
     * @return The game logic contract address
     */
    function gameLogic() external view returns (address);

    /**
     * @dev Gets sponsor information for a competition (needed for admin functions)
     * @param _competitionId Competition ID to query
     * @param _sponsor Sponsor address to query
     * @return sponsoredAmount Sponsored amount by this sponsor
     */
    function getSponsorInfo(
        uint256 _competitionId,
        address _sponsor
    ) external view returns (uint256 sponsoredAmount);

    /**
     * @dev Notifies the hub that a trade was executed by a trader contract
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
    ) external;

    /**
     * @dev Cancels a competition
     * @param _competitionId Competition ID to cancel
     */
    function cancelCompetition(uint256 _competitionId) external;

    /**
     * @dev Claims collateral from trader contract for cancelled competitions
     * @param _competitionId Competition ID to claim from
     */
    function claimCancelledCollateral(uint256 _competitionId) external;

    /**
     * @dev Re-enables a cancelled competition
     * @param _competitionId Competition ID to re-enable
     */
    function reEnableCompetition(uint256 _competitionId) external;

    /**
     * @notice Finalize a competition with winners and optionally withdraw collateral
     * @dev Supports both single-winner and multi-winner competitions
     * @param _competitionId Competition ID to finalize
     * @param _winners Array of winner addresses in order [1st, 2nd, 3rd] - for single winner, use [winner, address(0), address(0)]
     * @param _expiration Signature expiration timestamp
     * @param _signature EIP-712 signature for authorization
     * @param _withdrawCollateral Whether to also withdraw collateral from trader contracts
     */
    function finalizeCompetition(
        uint256 _competitionId,
        address[3] memory _winners,
        uint256 _expiration,
        bytes memory _signature,
        bool _withdrawCollateral
    ) external;

    /**
     * @dev Creates a deathmatch competition (user version - creator joins)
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
        uint16[3] calldata _prizeShares
    ) external returns (uint256);

    /**
     * @dev Creates a deathmatch competition (admin version - no fund transfers)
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
        uint16[3] calldata _prizeShares
    ) external;

    /**
     * @dev Gets participant data at a specific index
     * @param competitionId Competition ID
     * @param index Participant index
     * @return Participant address at the given index
     */
    function getParticipantAtIndex(
        uint256 competitionId,
        uint256 index
    ) external view returns (address);

    /**
     * @dev Gets the length of the participant list for a competition
     * @param competitionId Competition ID
     * @return Number of participants
     */
    function getParticipantListLength(
        uint256 competitionId
    ) external view returns (uint256);

    /**
     * @dev Joins a competition (protected version with signature)
     * @param _competitionId Competition ID to join
     * @param _expiration Signature expiration timestamp
     * @param _signature EIP-712 signature for authorization
     */
    function joinCompetition(
        uint256 _competitionId,
        uint256 _expiration,
        bytes memory _signature
    ) external;

    /**
     * @dev Sponsors a competition
     * @param _competitionId Competition ID to sponsor
     * @param _amount Sponsorship amount
     */
    function sponsorCompetition(
        uint256 _competitionId,
        uint256 _amount
    ) external;

    /**
     * @dev Sets a custom title for a competition (requires fee from settings)
     * @param _competitionId Competition ID to set title for
     * @param _title Custom title for the competition (bytes32)
     */
    function setCompetitionTitle(
        uint256 _competitionId,
        bytes32 _title
    ) external;

    /**
     * @dev Gets the effective status of a competition based on current conditions
     * @param _competitionId Competition ID to query
     * @return effectiveStatus The effective status considering time and participant conditions
     */
    function getEffectiveStatus(
        uint256 _competitionId
    ) external view returns (uint8 effectiveStatus);

    /**
     * @dev Checks if an address is a valid trader contract deployed by the hub
     * @param _trader The trader contract address to validate
     * @return isValid True if the address is a valid trader contract
     */
    function isValidTraderContract(
        address _trader
    ) external view returns (bool isValid);

    /**
     * @dev Checks if a competition is protected (requires signature to join)
     * @param competitionId Competition ID to check
     * @return Whether the competition is protected
     */
    function isCompetitionProtected(
        uint256 competitionId
    ) external view returns (bool);

    /**
     * @dev Gets competition collateral summary
     * @param _competitionId Competition ID
     * @return totalDepositedInHub Total collateral currently in the hub
     * @return totalDeployedToTraders Total collateral deployed to trading contracts
     * @return participantCount Number of participants
     */
    function getCompetitionCollateralSummary(
        uint256 _competitionId
    )
        external
        view
        returns (
            uint256 totalDepositedInHub,
            uint256 totalDeployedToTraders,
            uint256 participantCount
        );

    /**
     * @notice Allows a sponsor to claim their refund if competition is cancelled or no contest
     * @param _competitionId Competition ID
     */
    function claimSponsorship(uint256 _competitionId) external;

    /**
     * @notice Gets multi-winner configuration for a competition
     * @param _competitionId Competition ID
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
        );
}
