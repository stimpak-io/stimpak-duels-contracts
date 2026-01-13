// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

interface IReader {
    function getCompetitionInfo(
        uint256 _competitionId
    )
        external
        view
        returns (
            uint8 _status,
            address _market,
            uint256 _startTime,
            uint256 _endTime,
            uint256 _collateralAmount,
            uint256 _buyInAmount,
            address _buyInToken,
            uint256 _minParticipants,
            uint256 _maxParticipants,
            uint256 _totalParticipants,
            uint256 _totalPrizePool,
            address _winner,
            bool _isFinalized,
            bool _isCancelled
        );

    function getCompetitionDetails(
        uint256 _competitionId
    ) external view returns (address market, uint8 status, bool isHeadToHead);

    function getCompetitionResult(
        uint256 _competitionId
    )
        external
        view
        returns (
            uint256 prizePool,
            address winner,
            bool isFinalized,
            bool isCancelled
        );

    function getTradingContract(
        uint256 _competitionId,
        address _participant
    ) external view returns (address tradingContract);

    function getCompetition(
        uint256 _competitionId
    ) external view returns (address competitionId);

    function getCompetitionMarket(
        uint256 _competitionId
    ) external view returns (address);

    function getCompetitionStatus(
        uint256 _competitionId
    ) external view returns (uint8);

    function getCurrentCompetitionId() external view returns (uint256);

    function isBuyInTokenAccepted(address _token) external view returns (bool);

    function isMarketAccepted(address _market) external view returns (bool);

    function isCreator(address _address) external view returns (bool);

    function isAdmin(address _address) external view returns (bool);
}
