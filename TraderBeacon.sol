// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import "@openzeppelin/contracts/proxy/beacon/UpgradeableBeacon.sol";

contract TraderBeacon is UpgradeableBeacon {
    constructor(address implementation_) UpgradeableBeacon(implementation_, msg.sender) {
        // transferOwnership(msg.sender); // Removed as it's now handled in super
    }
}
