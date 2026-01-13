// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import "../order/IBaseOrderUtils.sol";

interface IExchangeRouter {
    enum DecreasePositionSwapType {
        NoSwap,
        SwapPnlTokenToCollateralToken,
        SwapCollateralTokenToPnlToken
    }

    enum OrderType {
        MarketSwap,
        LimitSwap,
        MarketIncrease,
        LimitIncrease,
        MarketDecrease,
        LimitDecrease,
        StopLossDecrease,
        Liquidation
    }

    function sendWnt(address receiver, uint256 amount) external payable;

    function sendTokens(
        address token,
        address receiver,
        uint256 amount
    ) external;

    function createOrder(
        IBaseOrderUtils.CreateOrderParams calldata params
    ) external payable returns (bytes32);

    function cancelOrder(bytes32 key) external payable;

    function router() external view returns (address);

    function claimCollateral(
        address[] memory markets,
        address[] memory tokens,
        uint256[] memory timeKeys,
        address receiver
    ) external returns (uint256[] memory);

    function claimFundingFees(
        address[] memory markets,
        address[] memory tokens,
        address receiver
    ) external returns (uint256[] memory);

    function setSavedCallbackContract(
        address market,
        address callbackContract
    ) external payable;
}
