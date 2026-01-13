// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import "@openzeppelin/contracts-upgradeable/access/OwnableUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";
import "./interfaces/ICompetitionHub.sol";
import "./interfaces/ISettings.sol";
import "./interfaces/IGameLogic.sol";
import "./interfaces/ITrader.sol";
import "./library/StimpakErrors.sol";

/**
 * @title Reader
 * @notice Provides read-only access to competition data
 * @dev Upgradeable contract that serves as the main interface for querying competition information
 */
contract Reader is OwnableUpgradeable, UUPSUpgradeable {
    ICompetitionHub public competitionHub;
    ISettings public settings;
    IGameLogic public gameLogic;

    /// @custom:oz-upgrades-unsafe-allow constructor
    constructor() {
        _disableInitializers();
    }

    /**
     * @notice Initializes the Reader contract
     * @param _hub Address of the CompetitionHub contract
     * @param _settings Address of the Settings contract
     */
    function initialize(address _hub, address _settings) external initializer {
        __Ownable_init_unchained(msg.sender);
        __UUPSUpgradeable_init_unchained();
        competitionHub = ICompetitionHub(_hub);
        settings = ISettings(_settings);
        gameLogic = IGameLogic(competitionHub.gameLogic());
    }

    /**
     * @notice Authorizes contract upgrades
     * @dev Only callable by owner
     * @param newImplementation Address of the new implementation
     */
    function _authorizeUpgrade(
        address newImplementation
    ) internal override onlyOwner {}

    /**
     * @notice Gets the current competition ID counter
     * @return The current competition ID counter
     */
    function getCurrentCompetitionId() public view returns (uint256) {
        return competitionHub.competitionIdCounter();
    }

    /**
     * @notice Gets comprehensive competition information
     * @param _competitionId The competition ID to query
     * @return status Competition status
     * @return market Market address
     * @return startTime Competition start time
     * @return endTime Competition end time
     * @return collateralAmount Required collateral amount
     * @return buyInAmount Required buy-in amount
     * @return buyInToken Buy-in token address
     * @return minParticipants Minimum participants required
     * @return maxParticipants Maximum participants allowed
     * @return totalParticipants Current number of participants
     * @return totalPrizePool Total prize pool
     * @return winner Winner address (if finalized)
     * @return isFinalized Whether competition is finalized
     * @return isCancelled Whether competition is cancelled
     */
    function getCompetitionInfo(
        uint256 _competitionId
    )
        external
        view
        returns (
            uint8 status,
            address market,
            uint256 startTime,
            uint256 endTime,
            uint256 collateralAmount,
            uint256 buyInAmount,
            address buyInToken,
            uint256 minParticipants,
            uint256 maxParticipants,
            uint256 totalParticipants,
            uint256 totalPrizePool,
            address winner,
            bool isFinalized,
            bool isCancelled
        )
    {
        (
            ,
            ,
            status,
            market,
            startTime,
            endTime,
            buyInAmount,
            buyInToken,
            collateralAmount,
            totalPrizePool,
            ,
            ,
            minParticipants,
            maxParticipants,
            winner,
            isFinalized,
            isCancelled,
            ,
            ,
            ,
            ,
            ,
            ,

        ) = competitionHub.getCompetitionData(_competitionId);

        totalParticipants = competitionHub.getParticipantListLength(
            _competitionId
        );
    }

    /**
     * @notice Gets basic competition details
     * @param _competitionId The competition ID to query
     * @return market Market address
     * @return status Competition status
     * @return isHeadToHead Whether it's head-to-head competition
     */
    function getCompetitionDetails(
        uint256 _competitionId
    ) external view returns (address, uint8, bool) {
        (
            bool isHeadToHead,
            ,
            uint8 status,
            address market,
            ,
            ,
            ,
            ,
            ,
            ,
            ,
            ,
            ,
            ,
            ,
            ,
            ,
            ,
            ,
            ,
            ,
            ,
            ,

        ) = competitionHub.getCompetitionData(_competitionId);

        return (market, status, isHeadToHead);
    }

    /**
     * @notice Gets competition result information
     * @param _competitionId The competition ID to query
     * @return prizePool Total prize pool
     * @return winner Winner address
     * @return isFinalized Whether competition is finalized
     * @return isCancelled Whether competition is cancelled
     */
    function getCompetitionResult(
        uint256 _competitionId
    ) external view returns (uint256, address, bool, bool) {
        (
            ,
            ,
            ,
            ,
            ,
            ,
            ,
            ,
            ,
            uint256 prizePool,
            ,
            ,
            ,
            ,
            address winner,
            bool isFinalized,
            bool isCancelled,
            ,
            ,
            ,
            ,
            ,
            ,

        ) = competitionHub.getCompetitionData(_competitionId);

        return (prizePool, winner, isFinalized, isCancelled);
    }

    /**
     * @notice Gets the trader contract address for a participant in a competition
     * @param _competitionId The competition ID
     * @param _participant The participant address
     * @return tradingContract The trader contract address
     */
    function getTradingContract(
        uint256 _competitionId,
        address _participant
    ) external view returns (address tradingContract) {
        return competitionHub.getTraderContract(_competitionId, _participant);
    }

    /**
     * @notice Gets the competition hub address (for backwards compatibility)
     * @param _competitionId The competition ID to query
     * @return competitionId The hub address
     */
    function getCompetition(
        uint256 _competitionId
    ) external view returns (address competitionId) {
        if (
            _competitionId == 0 ||
            _competitionId >= competitionHub.competitionIdCounter()
        ) revert StimpakErrors.InvalidCompetitionId();
        return address(competitionHub);
    }

    /**
     * @notice Checks if a buy-in token is accepted
     * @param _token The token address to check
     * @return Whether the token is accepted
     */
    function isBuyInTokenAccepted(address _token) external view returns (bool) {
        return settings.acceptedBuyInTokens(_token);
    }

    /**
     * @notice Checks if a trading market is accepted
     * @param _market The market address to check
     * @return Whether the market is accepted
     */
    function isMarketAccepted(address _market) external view returns (bool) {
        return settings.acceptedTradingMarkets(_market);
    }

    /**
     * @notice Checks if an address has admin role
     * @param _address The address to check
     * @return Whether the address is an admin
     */
    function isAdmin(address _address) external view returns (bool) {
        return settings.hasRole(settings.ADMIN_ROLE(), _address);
    }

    /**
     * @notice Gets the competition market address
     * @param _competitionId The competition ID to query
     * @return The market address
     */
    function getCompetitionMarket(
        uint256 _competitionId
    ) external view returns (address) {
        (
            ,
            ,
            ,
            address market,
            ,
            ,
            ,
            ,
            ,
            ,
            ,
            ,
            ,
            ,
            ,
            ,
            ,
            ,
            ,
            ,
            ,
            ,
            ,

        ) = competitionHub.getCompetitionData(_competitionId);
        return market;
    }

    /**
     * @notice Gets the competition status
     * @param _competitionId The competition ID to query
     * @return The competition status
     */
    function getCompetitionStatus(
        uint256 _competitionId
    ) external view returns (uint8) {
        return competitionHub.getEffectiveStatus(_competitionId);
    }

    /**
     * @notice Gets the participant count for a competition
     * @param competitionId Competition ID to query
     * @return The number of participants
     */
    function getParticipantCount(
        uint256 competitionId
    ) external view returns (uint256) {
        return competitionHub.getParticipantListLength(competitionId);
    }

    /**
     * @notice Checks if an address is a participant in a competition
     * @param competitionId Competition ID to check
     * @param participant Address to check
     * @return Whether the address is a participant
     */
    function isParticipant(
        uint256 competitionId,
        address participant
    ) external view returns (bool) {
        // Check if the participant has a trader contract (which means they participated)
        return
            competitionHub.getTraderContract(competitionId, participant) !=
            address(0);
    }

    /**
     * @notice Gets the current nonce for an address
     * @param user Address to get nonce for
     * @return The current nonce
     */
    function getNonce(address user) external view returns (uint256) {
        return gameLogic.getNonce(user);
    }

    /**
     * @notice Gets sponsor refund information
     * @param _competitionId Competition ID to query
     * @param _sponsor Sponsor address to query
     * @return canClaim Whether sponsor can claim refund
     * @return refundAmount Amount sponsor can claim (including fees)
     * @return grossAmount Original sponsored amount
     * @return feeAmount Platform fee amount
     */
    function getSponsorRefundInfo(
        uint256 _competitionId,
        address _sponsor
    )
        external
        view
        returns (
            bool canClaim,
            uint256 refundAmount,
            uint256 grossAmount,
            uint256 feeAmount
        )
    {
        uint8 effectiveStatus = competitionHub.getEffectiveStatus(
            _competitionId
        );
        grossAmount = competitionHub.getSponsorInfo(_competitionId, _sponsor);

        if (grossAmount == 0) {
            return (false, 0, 0, 0);
        }

        // Check if competition is eligible for sponsor refunds
        // Status codes: 5 = Cancelled, 6 = Elapsed, 7 = NoContest
        canClaim = (effectiveStatus == 5 ||
            effectiveStatus == 6 ||
            effectiveStatus == 7);

        if (canClaim) {
            feeAmount = settings.calculateSponsorFee(_sponsor, grossAmount);
            refundAmount = grossAmount; // Full refund including fees
        } else {
            feeAmount = 0;
            refundAmount = 0;
        }
    }
}
