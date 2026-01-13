// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

interface IOrderHandler {
    /**
     * @notice Cancels an order
     * @param key The order key to cancel
     */
    function cancelOrder(bytes32 key) external payable;
}
