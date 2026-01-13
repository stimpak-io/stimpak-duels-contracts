// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import "@openzeppelin/contracts/token/ERC20/IERC20.sol";

/**
 * @title PoolUtils
 * @dev Library for calculating prize pools and platform fees
 */
library PoolUtils {
    uint256 public constant PRECISION = 10000; // 100% = 10000

    /**
     * @dev Calculates platform fee from buy-in amount
     * @param buyInAmount The buy-in amount
     * @param platformFeePercentage Platform fee percentage in PRECISION units
     * @return platformFee The calculated platform fee
     * @return prizePool The remaining amount for prize pool
     */
    function calculatePoolDistribution(
        uint256 buyInAmount,
        uint256 platformFeePercentage
    ) internal pure returns (uint256 platformFee, uint256 prizePool) {
        require(platformFeePercentage < PRECISION, "Fee too high");
        
        platformFee = (buyInAmount * platformFeePercentage) / PRECISION;
        prizePool = buyInAmount - platformFee;
        
        return (platformFee, prizePool);
    }


} 