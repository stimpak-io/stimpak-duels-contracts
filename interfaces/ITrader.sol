// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

interface ITrader {
    function initialize(
        address _competitionHub,
        address _trader,
        address _settings,
        uint256 _competitionId
    ) external;

    function initCollateral(uint256 _amount) external;

    function openPosition(
        uint256 collateralAmountUsdc,
        uint256 _acceptablePrice,
        uint256 _size,
        uint256 _collateral,
        bool _isLong,
        uint256 _triggerPrice,
        bool _isStopOrder
    ) external payable;

    function closePosition(
        uint256 _acceptablePrice,
        uint256 _size,
        uint256 _collateral,
        bool _isLong,
        uint256 _minOutputAmount
    ) external payable;

    function withdrawCollateralToTrader(
        uint256 _amount
    ) external returns (uint256 withdrawn);

    function getAvailableCollateral() external view returns (uint256);

    function availableAmount() external view returns (uint256);

    function getTrader() external view returns (address);

    function claimFundingFees(
        address[] memory markets,
        address[] memory tokens,
        address receiver
    ) external returns (uint256[] memory claimedAmounts);

    function claimCollateral(
        address[] memory markets,
        address[] memory tokens,
        uint256[] memory timeKeys,
        address receiver
    ) external returns (uint256[] memory claimedAmounts);
}
