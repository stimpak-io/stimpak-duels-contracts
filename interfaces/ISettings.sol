// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import "@openzeppelin/contracts/token/ERC20/IERC20.sol";

interface ISettings {
    // Functions for updating settings
    function setPlatformFee(uint256 _feePercentage) external;

    function setGMXContracts(
        address _gmxExchangeRouter,
        address _orderVault,
        address _gmxRoleStore
    ) external;

    function setGMXControllerRole(bytes32 _gmxControllerRole) external;

    function setUiReceiverAddress(address _address) external;

    function setReferralCode(bytes32 _referralCode) external;

    function updateBuyInToken(address _token, bool _isAccepted) external;

    function updateTradingMarket(address _market, bool _isAccepted) external;

    function grantCompetitionCreator(address _account) external;

    function revokeCompetitionCreator(address _account) external;

    function setParameters(
        address _usdc,
        address _reader,
        address _traderBeacon,
        address _competitionManager,
        address _uiFeeReceiver,
        address _backendSigner,
        address _adminContract,
        bytes32 _referralCode,
        uint256 _platformFeePercentage,
        uint256 _callbackGasLimit
    ) external;

    // View functions for retrieving settings
    function platformFeePercentage() external view returns (uint256);

    function gmxRouter() external view returns (address);

    function gmxExchangeRouter() external view returns (address);

    function gmxOrderVault() external view returns (address);

    function gmxRoleStore() external view returns (address);

    function gmxControllerRole() external view returns (bytes32);

    function gmxOrderHandler() external view returns (address);

    function uiFeeReceiver() external view returns (address);

    function referralCode() external view returns (bytes32);

    function usdc() external view returns (IERC20);

    function acceptedBuyInTokens(address _token) external view returns (bool);

    function acceptedTradingMarkets(
        address _market
    ) external view returns (bool);

    function ADMIN_ROLE() external view returns (bytes32);

    function COMPETITION_CREATOR() external view returns (bytes32);

    function callbackGasLimit() external view returns (uint256);

    function hasRole(
        bytes32 role,
        address account
    ) external view returns (bool);

    function calculatePlatformFee(
        uint256 _amount
    ) external view returns (uint256);

    // Role management functions
    function grantRole(bytes32 role, address account) external;

    function revokeRole(bytes32 role, address account) external;

    function renounceRole(bytes32 role, address account) external;

    function getRoleMember(
        bytes32 role,
        uint256 index
    ) external view returns (address);

    function getRoleMemberCount(bytes32 role) external view returns (uint256);

    function PRECISION() external view returns (uint256);

    function reader() external view returns (address);

    function traderBeacon() external view returns (address);

    function COMPETITION_MANAGER() external view returns (bytes32);

    function h2hExpirationDuration() external view returns (uint256);

    // Add backend signer getter
    function backendSigner() external view returns (address);

    // Minimum specification getters
    function minCollateralAmount() external view returns (uint256);

    function minCompetitionDuration() external view returns (uint256);

    function minParticipants() external view returns (uint256);

    function maxParticipants() external view returns (uint256);

    function minBuyInAmounts(address _token) external view returns (uint256);

    // Minimum specification setters
    function setMinCollateralAmount(uint256 _minAmount) external;

    function setMinCompetitionDuration(uint256 _minDuration) external;

    function setMinParticipants(uint256 _minParticipants) external;

    function setMaxParticipants(uint256 _maxParticipants) external;

    function setH2HExpirationDuration(uint256 _duration) external;

    function setMinBuyInAmount(address _token, uint256 _minAmount) external;

    function setBatchMinBuyInAmounts(
        address[] calldata _tokens,
        uint256[] calldata _minAmounts
    ) external;

    // Events for tracking changes
    event PlatformFeeUpdated(uint256 newFeePercentage);
    event BuyInTokenUpdated(address token, bool isAccepted);
    event TradingMarketUpdated(address market, bool isAccepted);
    event GMXContractsUpdated(
        address router,
        address exchangeRouter,
        address orderVault,
        address roleStore
    );
    event GMXControllerRoleUpdated(bytes32 controllerRole);
    event UIFeeReceiverUpdated(address uiFeeReceiver);
    event ReferralAddressUpdated(bytes32 referralCode);
    event CompetitionAdminUpdated(address account, bool isGranted);
    event MinCollateralUpdated(uint256 minAmount);
    event MinDurationUpdated(uint256 minDuration);
    event MinParticipantsUpdated(uint256 minParticipants);
    event MaxParticipantsUpdated(uint256 maxParticipants);
    event H2HExpirationUpdated(uint256 duration);
    event MinBuyInAmountUpdated(address token, uint256 minAmount);

    function minH2HBuffer() external view returns (uint256);

    function maxH2HBuffer() external view returns (uint256);

    // H2H Expiry settings
    function minH2HExpiry() external view returns (uint256);

    function maxH2HExpiry() external view returns (uint256);

    function maxCompetitionDuration() external view returns (uint256);

    function setMinH2HExpiry(uint256 _minExpiry) external;

    function setMaxH2HExpiry(uint256 _maxExpiry) external;

    // Sponsor fee functions
    function setSponsorFeeExclusion(
        address _sponsor,
        bool _isExcluded
    ) external;

    function setSponsorFeePercentage(
        address _sponsor,
        uint256 _feePercentage
    ) external;

    function setDefaultSponsorFeePercentage(
        uint256 _defaultFeePercentage
    ) external;

    function defaultSponsorFeePercentage() external view returns (uint256);

    function getSponsorFeePercentage(
        address _sponsor
    ) external view returns (uint256);

    function calculateSponsorFee(
        address _sponsor,
        uint256 _sponsoredAmount
    ) external view returns (uint256);

    // Title fee functions
    function setTitleFee(uint256 _titleFee) external;

    function titleFee() external view returns (uint256);

    // Admin contract management
    function adminContract() external view returns (address);

    function setAdminContract(address _adminContract) external;

    // Competition creation pause toggle
    function competitionCreationPaused() external view returns (bool);

    function setCompetitionCreationPaused(bool _paused) external;
}
