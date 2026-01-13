// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";
import "@openzeppelin/contracts-upgradeable/access/OwnableUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/access/AccessControlUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/access/extensions/AccessControlEnumerableUpgradeable.sol";
import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "./interfaces/IReader.sol";
import "./interfaces/GMX/router/IExchangeRouter.sol";
import "./library/StimpakErrors.sol";

/**
 * @title Settings
 * @dev Manages global settings for GMX trading competitions
 */
contract Settings is
    Initializable,
    OwnableUpgradeable,
    UUPSUpgradeable,
    AccessControlEnumerableUpgradeable
{
    // ============ STATE VARIABLES ============

    bytes32 public constant ADMIN_ROLE = keccak256("ADMIN_ROLE");
    bytes32 public constant COMPETITION_CREATOR =
        keccak256("COMPETITION_CREATOR");
    bytes32 public constant COMPETITION_MANAGER =
        keccak256("COMPETITION_MANAGER");

    // Platform settings
    address public traderBeacon;
    IReader public reader;
    uint256 public constant PRECISION = 10000; // 100% = 10000
    uint256 public constant maxFeePercentage = 1500; // 15%
    uint256 public platformFeePercentage; // In PRECISION units (e.g., 500 = 5%)
    uint256 public callbackGasLimit;

    // GMX contract addresses and parameters
    address public gmxRouter;
    address public gmxExchangeRouter;
    address public gmxOrderVault;
    address public uiFeeReceiver;
    address public backendSigner;
    bytes32 public referralCode;

    // Token settings
    IERC20 public usdc;
    mapping(address => bool) public acceptedBuyInTokens;
    mapping(address => bool) public acceptedTradingMarkets;

    // Competition minimum specifications
    uint256 public minCollateralAmount; // Minimum collateral in USDC wei (6 decimals)
    uint256 public minCompetitionDuration; // Minimum duration in seconds
    uint256 public minParticipants; // Minimum number of participants
    uint256 public maxParticipants; // Maximum number of participants (0 = no limit)
    uint256 public h2hExpirationDuration; // Head-to-head expiration duration
    mapping(address => uint256) public minBuyInAmounts; // Minimum buy-in per token
    uint256 public minH2HBuffer; // Minimum buffer for H2H (in seconds)
    uint256 public maxH2HBuffer; // Maximum buffer for H2H (in seconds)

    // Sponsor fee settings
    mapping(address => bool) public sponsorFeeExclusions; // Sponsor addresses excluded from fees
    mapping(address => uint256) public sponsorFeePercentages; // Custom fee percentages for sponsors (in PRECISION units)
    uint256 public defaultSponsorFeePercentage; // Default sponsor fee percentage (in PRECISION units)

    // Title fee setting
    uint256 public titleFee; // Fee for setting custom competition titles (in USDC)

    // Admin contract management
    address public adminContract;

    // New variables added for contract upgrades (must be at end)
    uint256 public minH2HExpiry; // Minimum expiry for H2H (in seconds) - 4 hours default
    uint256 public maxH2HExpiry; // Maximum expiry for H2H (in seconds) - 7 days maximum

    address public gmxRoleStore;
    bytes32 public gmxControllerRole;
    uint256 public maxCompetitionDuration; // Maximum duration in seconds
    bool public competitionCreationPaused; // Pause toggle for competition creation

    bool public competitionCreationPaused; // Pause toggle for competition creation

    // ============ EVENTS ============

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
    event ReaderUpdated(address uiFeeReceiver);
    event TraderBeaconUpdated(address traderBeacon);
    event CallbackGasLimitUpdated(uint256 gasLimit);
    event ReferralAddressUpdated(bytes32 referralCode);
    event CompetitionAdminUpdated(address account, bool isGranted);
    event MinCollateralUpdated(uint256 minAmount);
    event MinDurationUpdated(uint256 minDuration);
    event MaxDurationUpdated(uint256 maxDuration);
    event MinParticipantsUpdated(uint256 minParticipants);
    event MaxParticipantsUpdated(uint256 maxParticipants);
    event H2HExpirationUpdated(uint256 duration);
    event MinBuyInAmountUpdated(address token, uint256 minAmount);
    event BackendSignerUpdated(address backendSigner);
    event MinH2HBufferUpdated(uint256 minBuffer);
    event MaxH2HBufferUpdated(uint256 maxBuffer);
    event MinH2HExpiryUpdated(uint256 minExpiry);
    event MaxH2HExpiryUpdated(uint256 maxExpiry);
    event SponsorFeeExclusionUpdated(address sponsor, bool isExcluded);
    event SponsorFeePercentageUpdated(address sponsor, uint256 feePercentage);
    event DefaultSponsorFeeUpdated(uint256 newDefaultFeePercentage);
    event TitleFeeUpdated(uint256 titleFee);
    event AdminContractUpdated(address adminContract);
    event CompetitionCreationPauseToggled(bool paused);

    // ============ MODIFIERS ============

    function _authorizeUpgrade(
        address newImplementation
    ) internal override onlyOwner {}

    // ============ INITIALIZER ============

    /// @custom:oz-upgrades-unsafe-allow constructor
    constructor() {
        _disableInitializers();
    }

    function initialize(
        address _usdc,
        address _uiFeeReceiver,
        address _backendSigner,
        bytes32 _referralCode,
        uint256 _platformFeePercentage,
        uint256 _callbackGasLimit,
        address _gmxExchangeRouter,
        address _orderVault,
        address _gmxRoleStore,
        bytes32 _gmxControllerRole
    ) public initializer {
        __Ownable_init_unchained(msg.sender);
        __UUPSUpgradeable_init_unchained();
        __AccessControl_init_unchained();

        _grantRole(DEFAULT_ADMIN_ROLE, msg.sender);
        _grantRole(ADMIN_ROLE, msg.sender);
        _grantRole(COMPETITION_MANAGER, msg.sender);

        // Set default minimum specifications
        minCollateralAmount = 10 * 10 ** 6; // $10 USDC (6 decimals)
        minCompetitionDuration = 1800; // 30 minutes (0.5 hours)
        minParticipants = 2; // Minimum 2 participants
        maxParticipants = 0; // No maximum limit (0 = unlimited)
        h2hExpirationDuration = 86400; // 24 hours for H2H proposals
        minH2HBuffer = 300; // 5 minutes
        maxH2HBuffer = 28800; // 8 hours
        minH2HExpiry = 14400; // 4 hours minimum
        maxH2HExpiry = 604800; // 7 days maximum
        maxCompetitionDuration = 2592000; // 30 days maximum

        // Set default sponsor fee percentage (5%)
        defaultSponsorFeePercentage = 500;

        // Initialize core contract addresses
        if (_usdc != (address(0))) {
            usdc = IERC20(_usdc);
            minBuyInAmounts[_usdc] = 5 * 10 ** 6; // $5 minimum buy-in
            acceptedBuyInTokens[_usdc] = true;
        }

        if (_uiFeeReceiver != (address(0))) {
            uiFeeReceiver = _uiFeeReceiver;
        }

        if (_backendSigner != (address(0))) {
            backendSigner = _backendSigner;
        }

        if (_referralCode != bytes32(0)) {
            referralCode = _referralCode;
        }

        if (_platformFeePercentage > 0) {
            if (_platformFeePercentage > maxFeePercentage) revert StimpakErrors.FeeTooHigh();
            platformFeePercentage = _platformFeePercentage;
        }

        if (_callbackGasLimit > 0) {
            callbackGasLimit = _callbackGasLimit;
        }

        // Initialize GMX contracts
        if (_gmxExchangeRouter != (address(0))) {
            if (_orderVault == address(0)) revert StimpakErrors.InvalidOrderVault();
            if (_gmxRoleStore == address(0)) revert StimpakErrors.InvalidRoleStore();

            gmxExchangeRouter = _gmxExchangeRouter;
            gmxRouter = address(IExchangeRouter(_gmxExchangeRouter).router());
            if (gmxRouter == address(0)) revert StimpakErrors.InvalidRouter();
            gmxOrderVault = _orderVault;
            gmxRoleStore = _gmxRoleStore;
        }

        if (_gmxControllerRole != bytes32(0)) {
            gmxControllerRole = _gmxControllerRole;
        }
    }

    // ============ EXTERNAL FUNCTIONS - ADMIN CONFIGURATION ============

    function setParameters(
        address _usdc,
        address _reader,
        address _traderBeacon,
        address _uiFeeReceiver,
        address _backendSigner,
        address _adminContract,
        bytes32 _referralCode,
        uint256 _platformFeePercentage,
        uint256 _callbackGasLimit,
        address _gmxExchangeRouter,
        address _orderVault,
        address _gmxRoleStore,
        bytes32 _gmxControllerRole
    ) external onlyRole(ADMIN_ROLE) {
        if (_platformFeePercentage > maxFeePercentage) revert StimpakErrors.FeeTooHigh();

        if (_usdc != (address(0))) {
            usdc = IERC20(_usdc);
            // Set default minimum buy-in amount for USDC ($5 with 6 decimals)
            if (minBuyInAmounts[_usdc] == 0) {
                minBuyInAmounts[_usdc] = 5 * 10 ** 6;
                acceptedBuyInTokens[_usdc] = true;
                emit MinBuyInAmountUpdated(_usdc, 5 * 10 ** 6);
            }
        }
        if (_reader != (address(0))) {
            reader = IReader(_reader);
            emit ReaderUpdated(_reader);
        }
        if (_traderBeacon != (address(0))) {
            traderBeacon = _traderBeacon;
            emit TraderBeaconUpdated(_traderBeacon);
        }

        if (_uiFeeReceiver != (address(0))) {
            uiFeeReceiver = _uiFeeReceiver;
            emit UIFeeReceiverUpdated(_uiFeeReceiver);
        }
        if (_backendSigner != (address(0))) {
            backendSigner = _backendSigner;
            emit BackendSignerUpdated(_backendSigner);
        }
        if (_adminContract != (address(0))) {
            adminContract = _adminContract;
            emit AdminContractUpdated(_adminContract);
        }
        if (_referralCode != (bytes32(0))) {
            referralCode = _referralCode;
            emit ReferralAddressUpdated(_referralCode);
        }
        if (_callbackGasLimit > 0) {
            callbackGasLimit = _callbackGasLimit;
            emit CallbackGasLimitUpdated(_callbackGasLimit);
        }

        // Set GMX contracts
        if (_gmxExchangeRouter != (address(0))) {
            if (_orderVault == address(0)) revert StimpakErrors.InvalidOrderVault();
            if (_gmxRoleStore == address(0)) revert StimpakErrors.InvalidRoleStore();

            gmxExchangeRouter = _gmxExchangeRouter;
            gmxRouter = address(IExchangeRouter(_gmxExchangeRouter).router());
            if (gmxRouter == address(0)) revert StimpakErrors.InvalidRouter();
            gmxOrderVault = _orderVault;
            gmxRoleStore = _gmxRoleStore;

            emit GMXContractsUpdated(
                address(IExchangeRouter(_gmxExchangeRouter).router()),
                _gmxExchangeRouter,
                _orderVault,
                _gmxRoleStore
            );
        }

        // Set GMX controller role
        if (_gmxControllerRole != bytes32(0)) {
            gmxControllerRole = _gmxControllerRole;
            emit GMXControllerRoleUpdated(_gmxControllerRole);
        }

        if (_platformFeePercentage > 0) {
            platformFeePercentage = _platformFeePercentage;
            emit PlatformFeeUpdated(_platformFeePercentage);
        }
    }

    // Using parent hasRole implementation

    function calculatePlatformFee(
        uint256 _amount
    ) external view returns (uint256) {
        return (_amount * platformFeePercentage) / PRECISION;
    }

    function updateBuyInToken(
        address _token,
        bool _isAccepted
    ) external onlyRole(ADMIN_ROLE) {
        if (_token == address(0)) revert StimpakErrors.InvalidTokenAddress();
        acceptedBuyInTokens[_token] = _isAccepted;

        // If enabling a token and no minimum is set, require manual setting
        if (_isAccepted && minBuyInAmounts[_token] == 0) {
            // Admin must call setMinBuyInAmount separately for new tokens
            // This ensures conscious decision on minimum amounts
        } else if (!_isAccepted) {
            // Clear minimum when token is no longer accepted
            if (minBuyInAmounts[_token] > 0) {
                minBuyInAmounts[_token] = 0;
                emit MinBuyInAmountUpdated(_token, 0);
            }
        }

        emit BuyInTokenUpdated(_token, _isAccepted);
    }

    function updateTradingMarket(
        address _market,
        bool _isAccepted
    ) external onlyRole(ADMIN_ROLE) {
        if (_market == address(0)) revert StimpakErrors.InvalidMarketAddress();
        acceptedTradingMarkets[_market] = _isAccepted;
        emit TradingMarketUpdated(_market, _isAccepted);
    }

    // ============ PLATFORM FEE MANAGEMENT ============

    /**
     * @notice Set the platform fee percentage
     * @param _platformFeePercentage The new platform fee percentage (in PRECISION units, e.g., 500 = 5%)
     */
    function setPlatformFee(
        uint256 _platformFeePercentage
    ) external onlyRole(ADMIN_ROLE) {
        if (_platformFeePercentage > maxFeePercentage) revert StimpakErrors.FeeExceedsMaximum();
        platformFeePercentage = _platformFeePercentage;
        emit PlatformFeeUpdated(_platformFeePercentage);
    }

    // Competition minimum specification setters
    function setMinCollateralAmount(
        uint256 _minAmount
    ) external onlyRole(ADMIN_ROLE) {
        if (_minAmount == 0) revert StimpakErrors.MinCollateralMustBePositive();
        minCollateralAmount = _minAmount;
        emit MinCollateralUpdated(_minAmount);
    }

    function setMinCompetitionDuration(
        uint256 _minDuration
    ) external onlyRole(ADMIN_ROLE) {
        if (_minDuration == 0) revert StimpakErrors.MinDurationMustBePositive();
        if (_minDuration >= maxCompetitionDuration) revert StimpakErrors.MinDurationMustBeLessThanMax();
        minCompetitionDuration = _minDuration;
        emit MinDurationUpdated(_minDuration);
    }

    function setMaxCompetitionDuration(
        uint256 _maxDuration
    ) external onlyRole(ADMIN_ROLE) {
        if (_maxDuration <= minCompetitionDuration) revert StimpakErrors.MaxDurationMustBeGreaterThanMin();
        maxCompetitionDuration = _maxDuration;
        emit MaxDurationUpdated(_maxDuration);
    }

    function setMinParticipants(
        uint256 _minParticipants
    ) external onlyRole(ADMIN_ROLE) {
        if (_minParticipants < 2) revert StimpakErrors.MinParticipantsMustBeAtLeastTwo();
        minParticipants = _minParticipants;
        emit MinParticipantsUpdated(_minParticipants);
    }

    function setMaxParticipants(
        uint256 _maxParticipants
    ) external onlyRole(ADMIN_ROLE) {
        // _maxParticipants can be 0 for unlimited
        if (_maxParticipants != 0 && _maxParticipants < minParticipants) revert StimpakErrors.MaxMustBeZeroOrGreaterThanMin();
        maxParticipants = _maxParticipants;
        emit MaxParticipantsUpdated(_maxParticipants);
    }

    function setH2HExpirationDuration(
        uint256 _duration
    ) external onlyRole(ADMIN_ROLE) {
        if (_duration < 3600) revert StimpakErrors.H2HExpirationMustBeAtLeastOneHour();
        h2hExpirationDuration = _duration;
        emit H2HExpirationUpdated(_duration);
    }

    function setMinBuyInAmount(
        address _token,
        uint256 _minAmount
    ) external onlyRole(ADMIN_ROLE) {
        if (_token == address(0)) revert StimpakErrors.InvalidTokenAddress();
        if (!acceptedBuyInTokens[_token]) revert StimpakErrors.TokenNotAccepted();
        if (_minAmount == 0) revert StimpakErrors.MinAmountMustBePositive();
        minBuyInAmounts[_token] = _minAmount;
        emit MinBuyInAmountUpdated(_token, _minAmount);
    }

    // Batch set minimum buy-in amounts for multiple tokens
    function setBatchMinBuyInAmounts(
        address[] calldata _tokens,
        uint256[] calldata _minAmounts
    ) external onlyRole(ADMIN_ROLE) {
        if (_tokens.length != _minAmounts.length) revert StimpakErrors.ArraysLengthMismatch();
        if (_tokens.length == 0) revert StimpakErrors.EmptyArrays();

        for (uint256 i = 0; i < _tokens.length; i++) {
            if (_tokens[i] == address(0)) revert StimpakErrors.InvalidTokenAddress();
            if (!acceptedBuyInTokens[_tokens[i]]) revert StimpakErrors.TokenNotAccepted();
            if (_minAmounts[i] == 0) revert StimpakErrors.MinAmountMustBePositive();

            minBuyInAmounts[_tokens[i]] = _minAmounts[i];
            emit MinBuyInAmountUpdated(_tokens[i], _minAmounts[i]);
        }
    }

    function setMinH2HBuffer(uint256 _minBuffer) external onlyRole(ADMIN_ROLE) {
        if (_minBuffer == 0) revert StimpakErrors.MinBufferMustBePositive();
        if (_minBuffer >= maxH2HBuffer) revert StimpakErrors.MinBufferMustBeLessThanMax();
        minH2HBuffer = _minBuffer;
        emit MinH2HBufferUpdated(_minBuffer);
    }

    function setMaxH2HBuffer(uint256 _maxBuffer) external onlyRole(ADMIN_ROLE) {
        if (_maxBuffer <= minH2HBuffer) revert StimpakErrors.MaxBufferMustBeGreaterThanMin();
        maxH2HBuffer = _maxBuffer;
        emit MaxH2HBufferUpdated(_maxBuffer);
    }

    function getMinH2HExpiry() external view returns (uint256) {
        return minH2HExpiry;
    }

    function setMinH2HExpiry(uint256 _minExpiry) external onlyRole(ADMIN_ROLE) {
        if (_minExpiry == 0) revert StimpakErrors.MinExpiryMustBePositive();
        if (_minExpiry >= maxH2HExpiry) revert StimpakErrors.MinExpiryMustBeLessThanMax();
        minH2HExpiry = _minExpiry;
        emit MinH2HExpiryUpdated(_minExpiry);
    }

    function getMaxH2HExpiry() external view returns (uint256) {
        return maxH2HExpiry;
    }

    function setMaxH2HExpiry(uint256 _maxExpiry) external onlyRole(ADMIN_ROLE) {
        if (_maxExpiry <= minH2HExpiry) revert StimpakErrors.MaxExpiryMustBeGreaterThanMin();
        maxH2HExpiry = _maxExpiry;
        emit MaxH2HExpiryUpdated(_maxExpiry);
    }

    // Role management functions - using parent implementation

    // Sponsor fee management functions
    function setSponsorFeeExclusion(
        address _sponsor,
        bool _isExcluded
    ) external onlyRole(ADMIN_ROLE) {
        if (_sponsor == address(0)) revert StimpakErrors.InvalidTokenAddress();
        sponsorFeeExclusions[_sponsor] = _isExcluded;
        emit SponsorFeeExclusionUpdated(_sponsor, _isExcluded);
    }

    function setSponsorFeePercentage(
        address _sponsor,
        uint256 _feePercentage
    ) external onlyRole(ADMIN_ROLE) {
        if (_sponsor == address(0)) revert StimpakErrors.InvalidTokenAddress();
        if (_feePercentage > maxFeePercentage) revert StimpakErrors.FeePercentageExceedsMaximum();
        sponsorFeePercentages[_sponsor] = _feePercentage;
        emit SponsorFeePercentageUpdated(_sponsor, _feePercentage);
    }

    function setDefaultSponsorFeePercentage(
        uint256 _defaultFeePercentage
    ) external onlyRole(ADMIN_ROLE) {
        if (_defaultFeePercentage > maxFeePercentage) revert StimpakErrors.FeePercentageExceedsMaximum();
        defaultSponsorFeePercentage = _defaultFeePercentage;
        emit DefaultSponsorFeeUpdated(_defaultFeePercentage);
    }

    function setTitleFee(uint256 _titleFee) external onlyRole(ADMIN_ROLE) {
        titleFee = _titleFee;
        emit TitleFeeUpdated(_titleFee);
    }

    function getSponsorFeePercentage(
        address _sponsor
    ) external view returns (uint256) {
        if (sponsorFeeExclusions[_sponsor]) {
            return 0; // No fee for excluded sponsors
        }

        uint256 customFee = sponsorFeePercentages[_sponsor];
        if (customFee > 0) {
            return customFee; // Return custom fee if set
        }

        return defaultSponsorFeePercentage; // Return default sponsor fee
    }

    function calculateSponsorFee(
        address _sponsor,
        uint256 _sponsoredAmount
    ) external view returns (uint256) {
        uint256 feePercentage = this.getSponsorFeePercentage(_sponsor);
        return (_sponsoredAmount * feePercentage) / PRECISION;
    }

    /**
     * @dev Sets the admin contract address
     * Only callable by admin role
     * @param _adminContract Address of the admin contract
     */
    function setAdminContract(
        address _adminContract
    ) external onlyRole(ADMIN_ROLE) {
        if (_adminContract == address(0)) revert StimpakErrors.InvalidTokenAddress();
        adminContract = _adminContract;
        emit AdminContractUpdated(_adminContract);
    }

    /**
     * @dev Pauses or unpauses competition creation
     * Only callable by admin role
     * @param _paused Whether competition creation should be paused
     */
    function setCompetitionCreationPaused(
        bool _paused
    ) external onlyRole(ADMIN_ROLE) {
        competitionCreationPaused = _paused;
        emit CompetitionCreationPauseToggled(_paused);
    }
}



