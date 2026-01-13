// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import "@openzeppelin/contracts/utils/cryptography/ECDSA.sol";
import "./interfaces/ICompetitionHub.sol";
import "./interfaces/ISettings.sol";
import "./interfaces/GMX/router/IExchangeRouter.sol";
import "./interfaces/GMX/order/IBaseOrderUtils.sol";
import "./interfaces/GMX/callback/IOrderCallbackReceiver.sol";
import "./interfaces/IGameLogic.sol";
import "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";
import "./interfaces/IReader.sol";
import "./library/StimpakErrors.sol";

// Interface for GMX RoleStore
interface IRoleStore {
    function hasRole(
        address account,
        bytes32 roleKey
    ) external view returns (bool);
}

// Interface for GMX StrictBank (OrderVault) to check tracked balances
interface IStrictBank {
    function tokenBalances(address token) external view returns (uint256);
}

contract Trader is Initializable {
    using SafeERC20 for IERC20;
    using ECDSA for bytes32;

    address public competitionHub; // Slot 0
    address public trader; // Slot 1
    ISettings public settings; // Slot 2
    IExchangeRouter public exchangeRouter; // Slot 3
    IERC20 public usdc; // Slot 4
    uint256 public availableAmount; // Slot 5
    uint256 public cancellationSnapshot; // Slot 6
    IReader public reader; // Slot 7
    uint256 public competitionId; // Slot 8
    bool collateralInitialized; // Slot 9
    IGameLogic public gameLogic; // Slot 9
    uint256 public activeConditionalOrders; // Slot 10
    mapping(bytes32 => bool) public validOrderKeys; // Slot 11

    // EIP-712 Domain
    bytes32 private constant EIP712_DOMAIN_TYPEHASH =
        keccak256(
            "EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)"
        );

    bytes32 private DOMAIN_SEPARATOR;

    // ============ STRUCTS ============

    /**
     * @notice Parameters for conditional orders (take profit / stop loss)
     * @param enabled Whether to create this conditional order
     * @param triggerPrice Price that triggers the order (30-decimal scaled)
     * @param acceptablePrice Maximum acceptable execution price for slippage protection
     * @param sizeDelta Amount of position to close (in USD, 30-decimal scaled)
     * @param initialCollateralDeltaAmount Amount of collateral to remove from position
     * @param executionFee ETH fee for order execution
     */
    struct ConditionalOrderParams {
        bool enabled;
        uint256 triggerPrice;
        uint256 acceptablePrice;
        uint256 sizeDelta;
        uint256 initialCollateralDeltaAmount;
        uint256 executionFee;
    }

    // ============ EVENTS ============

    event PositionExecuted(
        bytes32 indexed orderKey,
        uint256 size,
        bool isLong,
        bool isIncrease
    );

    event OrderCancelled(bytes32 indexed orderKey);

    event WithdrawCollateral(address owner, uint256 amount);
    event BalanceUpdated(uint256 newAvailableAmount);
    event ReroutedEth(address owner, uint256 amount);
    event EthForwardFailed(address indexed recipient, uint256 amount);
    event TokenSwept(
        address indexed token,
        address indexed recipient,
        uint256 amount
    );
    event LiquidationClaimFulfilled(bytes32 txHash, uint256 amount);
    event FundingFeesClaimed(
        address[] markets,
        address[] tokens,
        address receiver,
        uint256[] amounts
    );
    event CollateralClaimed(
        address[] markets,
        address[] tokens,
        uint256[] timeKeys,
        address receiver,
        uint256[] amounts
    );

    // New events for better error tracking and subgraph compatibility
    event PositionExecutionFailed(
        bytes32 indexed orderKey,
        string reason,
        uint256 size,
        bool isLong,
        bool isIncrease
    );

    event OrderApprovalFailed(
        string token,
        address spender,
        uint256 amount,
        string reason
    );

    event GMXCallFailed(
        string functionName,
        string reason,
        string additionalData
    );

    event CollateralTransferFailed(
        address recipient,
        uint256 amount,
        string reason
    );

    event OrderCreationFailed(string orderType, string reason);

    // Enhanced events for new order functionality
    event LimitOrderCreated(
        bytes32 indexed orderKey,
        uint256 triggerPrice,
        uint256 size,
        bool isLong
    );

    event StopOrderCreated(
        bytes32 indexed orderKey,
        uint256 triggerPrice,
        uint256 size,
        bool isLong
    );

    event ConditionalOrdersCreated(
        bytes32 indexed takeProfitKey,
        bytes32 indexed stopLossKey,
        bool takeProfitEnabled,
        bool stopLossEnabled
    );

    // ============ MODIFIERS ============

    // Modifiers
    modifier onlyTrader() {
        if (msg.sender != trader) revert StimpakErrors.OnlyTrader();
        _;
    }

    modifier onlyCompetitionHubOrTrader() {
        if (msg.sender != trader && msg.sender != competitionHub)
            revert StimpakErrors.OnlyTraderOrHub();
        _;
    }

    modifier onlyCompetitionHub() {
        if (msg.sender != competitionHub) revert StimpakErrors.OnlyHub();
        _;
    }

    modifier onlyGmxOrderHandler() {
        if (
            !IRoleStore(settings.gmxRoleStore()).hasRole(
                msg.sender,
                settings.gmxControllerRole()
            )
        ) revert StimpakErrors.OnlyGmxHandler();
        _;
    }

    modifier onlyAdmin() {
        if (msg.sender != settings.adminContract())
            revert StimpakErrors.OnlyAdmin();
        _;
    }

    /**
     * @notice Initializes the trader contract
     * @param _competitionHub Address of the competition hub
     * @param _trader Address of the trader
     * @param _settings Address of the settings contract
     * @param _competitionId Competition ID
     */
    function initialize(
        address _competitionHub,
        address _trader,
        address _settings,
        uint256 _competitionId
    ) public initializer {
        if (_competitionHub == address(0)) revert StimpakErrors.InvalidHub();
        if (_trader == address(0)) revert StimpakErrors.InvalidTrader();
        if (_settings == address(0)) revert StimpakErrors.InvalidSettings();

        competitionHub = _competitionHub;
        settings = ISettings(_settings);
        trader = _trader;
        competitionId = _competitionId;
        // exchangeRouter is deprecated, we use settings.gmxExchangeRouter() dynamically
        // exchangeRouter = IExchangeRouter(settings.gmxExchangeRouter());
        usdc = settings.usdc();
        reader = IReader(settings.reader());
        gameLogic = IGameLogic(ICompetitionHub(_competitionHub).gameLogic());

        // Initialize EIP-712 domain
        DOMAIN_SEPARATOR = keccak256(
            abi.encode(
                EIP712_DOMAIN_TYPEHASH,
                keccak256(bytes("StimpakDuels")),
                keccak256(bytes("1")),
                block.chainid,
                address(this)
            )
        );

        // Set up callback contract for automatic liquidation handling
        _setSavedCallbackContract();
    }

    // New callback function for GMX v2.2 compatibility
    function afterOrderExecution(
        bytes32 key,
        EventUtils.EventLogData memory orderData,
        EventUtils.EventLogData memory eventData
    ) external onlyGmxOrderHandler {
        // Get order type using the new EventLogData structure
        uint256 orderTypeValue = _getUintFromEventData(orderData, "orderType");
        Order.OrderType orderType = Order.OrderType(orderTypeValue);

        // Validate order key for non-liquidation orders
        // For liquidations, validate that the account matches this contract
        if (orderType == Order.OrderType.Liquidation) {
            address account = _getAddressFromEventData(orderData, "account");
            if (account != address(this))
                revert StimpakErrors.InvalidLiquidationAccount();
        } else {
            if (!validOrderKeys[key]) revert StimpakErrors.InvalidOrderKey();
            delete validOrderKeys[key];
        }

        // Handle different order types
        if (
            orderType == Order.OrderType.MarketDecrease ||
            orderType == Order.OrderType.LimitDecrease ||
            orderType == Order.OrderType.StopLossDecrease ||
            orderType == Order.OrderType.Liquidation
        ) {
            // Use safe key lookup instead of direct index access
            availableAmount += _getUintFromEventData(eventData, "outputAmount");

            if (
                orderType == Order.OrderType.LimitDecrease ||
                orderType == Order.OrderType.StopLossDecrease
            ) {
                if (activeConditionalOrders > 0) {
                    activeConditionalOrders--;
                }
            }
        }

        // Get position size from orderData for notification
        uint256 sizeDeltaUsd = _getUintFromEventData(orderData, "sizeDeltaUsd");

        // Notify CompetitionHub about the trade
        ICompetitionHub(competitionHub).notifyTrade(
            competitionId,
            trader,
            address(this),
            key,
            sizeDeltaUsd
        );
    }

    // New callback function for GMX v2.2 compatibility
    function afterOrderCancellation(
        bytes32 key,
        EventUtils.EventLogData memory orderData,
        EventUtils.EventLogData memory /* eventData */
    ) external onlyGmxOrderHandler {
        // Validate order key
        if (!validOrderKeys[key]) revert StimpakErrors.InvalidOrderKey();
        delete validOrderKeys[key];

        // Get order type using the new EventLogData structure
        uint256 orderTypeValue = _getUintFromEventData(orderData, "orderType");
        Order.OrderType orderType = Order.OrderType(orderTypeValue);

        if (
            orderType == Order.OrderType.MarketIncrease ||
            orderType == Order.OrderType.LimitIncrease ||
            orderType == Order.OrderType.StopIncrease
        ) {
            // Get the collateral amount from the order data
            uint256 collateralAmount = _getUintFromEventData(
                orderData,
                "initialCollateralDeltaAmount"
            );
            availableAmount += collateralAmount;

            return;
        }

        if (
            orderType == Order.OrderType.LimitDecrease ||
            orderType == Order.OrderType.StopLossDecrease
        ) {
            if (activeConditionalOrders > 0) {
                activeConditionalOrders--;
            }
        }
    }

    // Helper function to get uint value from EventLogData
    function _getUintFromEventData(
        EventUtils.EventLogData memory data,
        string memory key
    ) internal pure returns (uint256) {
        for (uint256 i = 0; i < data.uintItems.items.length; i++) {
            if (
                keccak256(bytes(data.uintItems.items[i].key)) ==
                keccak256(bytes(key))
            ) {
                return data.uintItems.items[i].value;
            }
        }
        revert("Key not found in EventLogData");
    }

    // Helper function to get address value from EventLogData
    function _getAddressFromEventData(
        EventUtils.EventLogData memory data,
        string memory key
    ) internal pure returns (address) {
        for (uint256 i = 0; i < data.addressItems.items.length; i++) {
            if (
                keccak256(bytes(data.addressItems.items[i].key)) ==
                keccak256(bytes(key))
            ) {
                return data.addressItems.items[i].value;
            }
        }
        revert("Address key not found in EventLogData");
    }

    /**
     * @notice Initializes collateral for the trader
     * @param _amount Amount of collateral to initialize
     * @dev Only callable by CompetitionHub
     */
    function initCollateral(uint256 _amount) public onlyCompetitionHub {
        if (_amount == 0) revert StimpakErrors.InvalidAmount();
        if (collateralInitialized) revert StimpakErrors.AlreadyInitialized();
        availableAmount = _amount;
        collateralInitialized = true;
    }

    /**
     * @notice Helper function for token approvals - reduces code duplication
     * @param amount Amount to approve for various contracts
     */
    function _approveTokens(uint256 amount) private {
        // Approve GMX router to spend USDC
        usdc.approve(
            IExchangeRouter(settings.gmxExchangeRouter()).router(),
            amount
        );
    }

    // ============ HELPER FUNCTIONS ============

    /**
     * @notice Creates a conditional order with enhanced error handling
     * @param params Order parameters
     * @param orderType Order type (LimitDecrease or StopLossDecrease)
     * @param _isLong Whether the position is long
     * @return orderKey The created order key (bytes32(0) if failed)
     */
    function _createConditionalOrderSafe(
        ConditionalOrderParams memory params,
        Order.OrderType orderType,
        bool _isLong
    ) internal returns (bytes32) {
        try
            this._createConditionalOrderInternal(params, orderType, _isLong)
        returns (bytes32 orderKey) {
            return orderKey;
        } catch Error(string memory reason) {
            emit GMXCallFailed("createConditionalOrder", reason, "");
            return bytes32(0);
        } catch {
            emit GMXCallFailed("createConditionalOrder", "Unknown error", "");
            return bytes32(0);
        }
    }

    /**
     * @notice Internal wrapper for conditional order creation (needed for try-catch)
     * @param params Order parameters
     * @param orderType Order type
     * @param _isLong Whether the position is long
     * @return orderKey The created order key
     */
    function _createConditionalOrderInternal(
        ConditionalOrderParams memory params,
        Order.OrderType orderType,
        bool _isLong
    ) external returns (bytes32) {
        if (msg.sender != address(this)) revert StimpakErrors.InternalOnly();
        return _createConditionalOrder(params, orderType, _isLong);
    }

    /**
     * @notice Opens a position supporting market, limit, and stop orders
     * @param collateralAmountUsdc Collateral amount in USDC
     * @param _acceptablePrice Acceptable price for the trade
     * @param _size Trade size
     * @param _collateral Collateral for the trade
     * @param _isLong Whether it's a long position
     * @param _triggerPrice Trigger price for the order (0 = market order, >0 = limit/stop order)
     * @param _isStopOrder Whether this is a stop order (only applies when _triggerPrice > 0)
     */
    function openPosition(
        uint256 collateralAmountUsdc,
        uint256 _acceptablePrice,
        uint256 _size,
        uint256 _collateral,
        bool _isLong,
        uint256 _triggerPrice,
        bool _isStopOrder
    ) external payable onlyCompetitionHubOrTrader {
        if (reader.getCompetitionStatus(competitionId) != 2)
            revert StimpakErrors.NotActive();
        if (collateralAmountUsdc > availableAmount)
            revert StimpakErrors.InsufficientCollateral();

        // Prevent sweep attack: revert if OrderVault has untracked funds
        address orderVault = settings.gmxOrderVault();
        if (
            usdc.balanceOf(orderVault) !=
            IStrictBank(orderVault).tokenBalances(address(usdc))
        ) {
            revert StimpakErrors.UntrackedFundsInOrderVault();
        }

        cancellationSnapshot = availableAmount;
        availableAmount -= collateralAmountUsdc;

        // Simplified approvals
        _approveTokens(collateralAmountUsdc);

        // Transfer ETH and tokens to GMX
        IExchangeRouter(settings.gmxExchangeRouter()).sendWnt{value: msg.value}(
            settings.gmxOrderVault(),
            msg.value
        );

        IExchangeRouter(settings.gmxExchangeRouter()).sendTokens(
            address(usdc),
            settings.gmxOrderVault(),
            collateralAmountUsdc
        );

        IBaseOrderUtils.CreateOrderParamsAddresses
            memory addresses = IBaseOrderUtils.CreateOrderParamsAddresses({
                receiver: msg.sender,
                cancellationReceiver: address(0),
                callbackContract: address(this),
                uiFeeReceiver: address(settings.uiFeeReceiver()),
                market: reader.getCompetitionMarket(competitionId),
                initialCollateralToken: address(usdc),
                swapPath: new address[](0)
            });

        IBaseOrderUtils.CreateOrderParamsNumbers
            memory numbers = IBaseOrderUtils.CreateOrderParamsNumbers({
                sizeDeltaUsd: _size,
                initialCollateralDeltaAmount: _collateral,
                triggerPrice: _triggerPrice,
                acceptablePrice: _acceptablePrice,
                executionFee: msg.value,
                callbackGasLimit: settings.callbackGasLimit(),
                minOutputAmount: 0,
                validFromTime: 0
            });

        // Determine order type based on trigger price and stop flag
        Order.OrderType orderType;
        if (_triggerPrice == 0) {
            orderType = Order.OrderType.MarketIncrease;
        } else if (_isStopOrder) {
            orderType = Order.OrderType.StopIncrease;
        } else {
            orderType = Order.OrderType.LimitIncrease;
        }

        IBaseOrderUtils.CreateOrderParams memory params = IBaseOrderUtils
            .CreateOrderParams({
                addresses: addresses,
                numbers: numbers,
                orderType: orderType,
                decreasePositionSwapType: Order.DecreasePositionSwapType.NoSwap,
                isLong: _isLong,
                shouldUnwrapNativeToken: false,
                autoCancel: false,
                referralCode: settings.referralCode(),
                dataList: new bytes32[](0) // Using bytes32[] as per interface
            });

        // Enhanced order creation with error handling
        bytes32 orderKey = IExchangeRouter(settings.gmxExchangeRouter())
            .createOrder(params);
        if (orderKey == bytes32(0)) revert StimpakErrors.OrderFailed();
        validOrderKeys[orderKey] = true;

        // Emit appropriate event based on order type
        if (_triggerPrice == 0) {
            emit PositionExecuted(orderKey, _size, _isLong, true);
        } else if (_isStopOrder) {
            emit StopOrderCreated(orderKey, _triggerPrice, _size, _isLong);
        } else {
            emit LimitOrderCreated(orderKey, _triggerPrice, _size, _isLong);
        }
    }

    /**
     * @notice Adds stop loss and take profit orders for an existing position
     * @param tpParams Take profit order parameters (use enabled=false to skip)
     * @param slParams Stop loss order parameters (use enabled=false to skip)
     * @param _isLong Whether the position is long (for proper order direction)
     */
    function addStopLossAndTakeProfit(
        ConditionalOrderParams memory tpParams,
        ConditionalOrderParams memory slParams,
        bool _isLong
    ) external payable onlyTrader {
        if (!tpParams.enabled && !slParams.enabled)
            revert StimpakErrors.NoOrdersEnabled();

        // Calculate total execution fee needed
        uint256 totalFeeRequired = 0;
        if (tpParams.enabled) totalFeeRequired += tpParams.executionFee;
        if (slParams.enabled) totalFeeRequired += slParams.executionFee;
        if (msg.value < totalFeeRequired)
            revert StimpakErrors.InsufficientExecutionFee();

        bytes32 takeProfitKey = bytes32(0);
        bytes32 stopLossKey = bytes32(0);
        bool tpSuccess = false;
        bool slSuccess = false;

        // Create take profit order if enabled
        if (tpParams.enabled) {
            takeProfitKey = _createConditionalOrderSafe(
                tpParams,
                Order.OrderType.LimitDecrease,
                _isLong
            );
            tpSuccess = (takeProfitKey != bytes32(0));
            if (!tpSuccess) {
                emit OrderCreationFailed("TakeProfit", "Creation failed");
            }
        }

        // Create stop loss order if enabled
        if (slParams.enabled) {
            stopLossKey = _createConditionalOrderSafe(
                slParams,
                Order.OrderType.StopLossDecrease,
                _isLong
            );
            slSuccess = (stopLossKey != bytes32(0));
            if (!slSuccess) {
                emit OrderCreationFailed("StopLoss", "Creation failed");
            }
        }

        // Require at least one order succeeded if any were enabled
        if (
            (tpParams.enabled && !tpSuccess) || (slParams.enabled && !slSuccess)
        ) revert StimpakErrors.AllOrdersMustSucceed();

        emit ConditionalOrdersCreated(
            takeProfitKey,
            stopLossKey,
            tpSuccess,
            slSuccess
        );
    }

    /**
     * @notice Internal function to create conditional orders (TP/SL)
     * @param params Order parameters
     * @param orderType Order type (LimitDecrease or StopLossDecrease)
     * @param _isLong Whether the position is long
     * @return orderKey The created order key
     */
    function _createConditionalOrder(
        ConditionalOrderParams memory params,
        Order.OrderType orderType,
        bool _isLong
    ) internal returns (bytes32) {
        if (activeConditionalOrders >= 10)
            revert StimpakErrors.MaxConditionalOrders();
        activeConditionalOrders++;

        // Send execution fee for this specific order
        // Send execution fee
        IExchangeRouter(settings.gmxExchangeRouter()).sendWnt{
            value: params.executionFee
        }(settings.gmxOrderVault(), params.executionFee);

        IBaseOrderUtils.CreateOrderParamsAddresses
            memory addresses = IBaseOrderUtils.CreateOrderParamsAddresses({
                receiver: address(this),
                cancellationReceiver: address(0),
                callbackContract: address(this),
                uiFeeReceiver: address(settings.uiFeeReceiver()),
                market: reader.getCompetitionMarket(competitionId),
                initialCollateralToken: address(usdc),
                swapPath: new address[](0)
            });

        IBaseOrderUtils.CreateOrderParamsNumbers
            memory numbers = IBaseOrderUtils.CreateOrderParamsNumbers({
                sizeDeltaUsd: params.sizeDelta,
                initialCollateralDeltaAmount: params
                    .initialCollateralDeltaAmount,
                triggerPrice: params.triggerPrice,
                acceptablePrice: params.acceptablePrice,
                executionFee: params.executionFee,
                callbackGasLimit: settings.callbackGasLimit(),
                minOutputAmount: 0,
                validFromTime: 0
            });

        IBaseOrderUtils.CreateOrderParams memory orderParams = IBaseOrderUtils
            .CreateOrderParams({
                addresses: addresses,
                numbers: numbers,
                orderType: orderType,
                decreasePositionSwapType: Order
                    .DecreasePositionSwapType
                    .SwapPnlTokenToCollateralToken,
                isLong: _isLong,
                shouldUnwrapNativeToken: false,
                autoCancel: true,
                referralCode: settings.referralCode(),
                dataList: new bytes32[](0)
            });

        bytes32 orderKey = IExchangeRouter(settings.gmxExchangeRouter())
            .createOrder(orderParams);
        if (orderKey == bytes32(0))
            revert StimpakErrors.ConditionalOrderFailed();
        validOrderKeys[orderKey] = true;
        return orderKey;
    }

    /**
     * @notice Closes a position with enhanced error handling for GMX interactions
     * @param _acceptablePrice Acceptable price for the trade
     * @param _size Trade size
     * @param _collateral Collateral for the trade
     * @param _isLong Whether it's a long position
     * @param _minOutputAmount Minimum output amount for slippage protection
     */
    function closePosition(
        uint256 _acceptablePrice,
        uint256 _size,
        uint256 _collateral,
        bool _isLong,
        uint256 _minOutputAmount
    ) external payable onlyTrader {
        if (reader.getCompetitionStatus(competitionId) <= 1)
            revert StimpakErrors.NotActive();

        // Simplified ETH transfer
        IExchangeRouter(settings.gmxExchangeRouter()).sendWnt{value: msg.value}(
            settings.gmxOrderVault(),
            msg.value
        );

        IBaseOrderUtils.CreateOrderParamsAddresses
            memory addresses = IBaseOrderUtils.CreateOrderParamsAddresses({
                receiver: address(this),
                cancellationReceiver: address(0),
                callbackContract: address(this),
                uiFeeReceiver: address(settings.uiFeeReceiver()),
                market: reader.getCompetitionMarket(competitionId),
                initialCollateralToken: address(usdc),
                swapPath: new address[](0)
            });

        IBaseOrderUtils.CreateOrderParamsNumbers
            memory numbers = IBaseOrderUtils.CreateOrderParamsNumbers({
                sizeDeltaUsd: _size,
                initialCollateralDeltaAmount: _collateral,
                triggerPrice: 0,
                acceptablePrice: _acceptablePrice,
                executionFee: msg.value,
                callbackGasLimit: settings.callbackGasLimit(),
                minOutputAmount: _minOutputAmount,
                validFromTime: 0
            });

        IBaseOrderUtils.CreateOrderParams memory params = IBaseOrderUtils
            .CreateOrderParams({
                addresses: addresses,
                numbers: numbers,
                orderType: Order.OrderType.MarketDecrease,
                decreasePositionSwapType: Order
                    .DecreasePositionSwapType
                    .SwapPnlTokenToCollateralToken,
                isLong: _isLong,
                shouldUnwrapNativeToken: false,
                autoCancel: false,
                referralCode: settings.referralCode(),
                dataList: new bytes32[](0) // Empty dataList for v2.2 compatibility
            });

        // Simplified order creation
        bytes32 orderKey = IExchangeRouter(settings.gmxExchangeRouter())
            .createOrder(params);
        if (orderKey == bytes32(0)) revert StimpakErrors.OrderFailed();
        validOrderKeys[orderKey] = true;
        emit PositionExecuted(orderKey, _size, _isLong, false);
    }

    /**
     * @notice Cancels a pending order with enhanced error handling
     * @param _orderKey The order key to cancel
     */
    function cancelOrder(bytes32 _orderKey) external onlyTrader {
        if (_orderKey == bytes32(0))
            revert StimpakErrors.InvalidOrderKeyParam();
        if (reader.getCompetitionStatus(competitionId) <= 1)
            revert StimpakErrors.NotActive();

        // Call the GMX ExchangeRouter to cancel the order with error handling
        try
            IExchangeRouter(settings.gmxExchangeRouter()).cancelOrder(_orderKey)
        {
            emit OrderCancelled(_orderKey);
        } catch Error(string memory reason) {
            emit GMXCallFailed("cancelOrder", reason, "");
            revert("Order cancellation failed");
        } catch {
            emit GMXCallFailed("cancelOrder", "Unknown error", "");
            revert("Order cancellation failed");
        }
    }

    /**
     * @notice Withdraws specified amount of collateral to trader with enhanced error handling
     * @param _amount Amount to withdraw (0 = withdraw all available)
     * @return withdrawn Amount withdrawn
     */
    function withdrawCollateralToTrader(
        uint256 _amount
    ) external returns (uint256 withdrawn) {
        if (msg.sender != competitionHub && msg.sender != trader)
            revert StimpakErrors.OnlyHubOrTrader();

        uint256 maxWithdrawable = usdc.balanceOf(address(this));
        uint256 withdrawalAmount;

        if (_amount == 0) {
            // Withdraw all available
            withdrawalAmount = maxWithdrawable;
            availableAmount = 0;
        } else {
            // Withdraw specific amount
            if (_amount == 0) revert StimpakErrors.AmountMustBePositive();
            if (_amount > availableAmount)
                revert StimpakErrors.ExceedsAvailable();
            if (_amount > maxWithdrawable)
                revert StimpakErrors.ExceedsBalance();
            withdrawalAmount = _amount;
            availableAmount -= _amount;
        }

        if (withdrawalAmount > 0) {
            // Enhanced transfer with error handling
            bool success = usdc.transfer(trader, withdrawalAmount);
            if (success) {
                emit WithdrawCollateral(trader, withdrawalAmount);
                withdrawn = withdrawalAmount;
            } else {
                emit CollateralTransferFailed(
                    trader,
                    withdrawalAmount,
                    "Transfer failed"
                );
                revert("Collateral transfer failed");
            }
        }

        return withdrawn;
    }

    /**
     * @dev Claims funding fees for the given markets and tokens on behalf of this trader contract.
     * Only callable by CompetitionAdmin contract.
     * Enhanced with error handling.
     *
     * @param markets An array of market addresses
     * @param tokens An array of token addresses, corresponding to the given markets
     * @param receiver The address to which the claimed fees should be sent
     * @return claimedAmounts Array of claimed amounts for each market-token pair
     */
    function claimFundingFees(
        address[] memory markets,
        address[] memory tokens,
        address receiver
    ) external onlyAdmin returns (uint256[] memory claimedAmounts) {
        // Enhanced GMX call with error handling
        try
            IExchangeRouter(settings.gmxExchangeRouter()).claimFundingFees(
                markets,
                tokens,
                receiver
            )
        returns (uint256[] memory amounts) {
            claimedAmounts = amounts;
            emit FundingFeesClaimed(markets, tokens, receiver, claimedAmounts);
        } catch Error(string memory reason) {
            emit GMXCallFailed("claimFundingFees", reason, "");
            revert("Funding fees claim failed");
        } catch {
            emit GMXCallFailed("claimFundingFees", "Unknown error", "");
            revert("Funding fees claim failed");
        }

        return claimedAmounts;
    }

    /**
     * @dev Claims collateral for the given markets and tokens on behalf of this trader contract.
     * Only callable by CompetitionAdmin contract.
     * Enhanced with error handling.
     *
     * @param markets An array of market addresses
     * @param tokens An array of token addresses, corresponding to the given markets
     * @param timeKeys An array of time keys for the collateral claims
     * @param receiver The address to which the claimed collateral should be sent
     * @return claimedAmounts Array of claimed amounts for each market-token pair
     */
    function claimCollateral(
        address[] memory markets,
        address[] memory tokens,
        uint256[] memory timeKeys,
        address receiver
    ) external onlyAdmin returns (uint256[] memory claimedAmounts) {
        if (markets.length != tokens.length || tokens.length != timeKeys.length)
            revert StimpakErrors.ArrayLengthMismatch();
        if (receiver == address(0)) revert StimpakErrors.InvalidReceiver();

        // Enhanced GMX call with error handling
        try
            IExchangeRouter(settings.gmxExchangeRouter()).claimCollateral(
                markets,
                tokens,
                timeKeys,
                receiver
            )
        returns (uint256[] memory amounts) {
            claimedAmounts = amounts;
            emit CollateralClaimed(
                markets,
                tokens,
                timeKeys,
                receiver,
                claimedAmounts
            );
        } catch Error(string memory reason) {
            emit GMXCallFailed("claimCollateral", reason, "");
            revert("Collateral claim failed");
        } catch {
            emit GMXCallFailed("claimCollateral", "Unknown error", "");
            revert("Collateral claim failed");
        }

        return claimedAmounts;
    }

    /**
     * @notice Internal function to set up callback contract for automatic liquidation handling
     * @dev This registers this contract as a callback for liquidations and ADLs
     */
    function _setSavedCallbackContract() internal {
        try
            IExchangeRouter(settings.gmxExchangeRouter())
                .setSavedCallbackContract(
                    reader.getCompetitionMarket(competitionId),
                    address(this)
                )
        {
            // Successfully set callback contract for automatic liquidation handling
        } catch {
            // Non-critical error - liquidations will still work but require manual claims
            // We don't revert here because the contract should still be functional
        }
    }

    /**
     * @notice Attempts to forward received ETH to trader, non-reverting
     * @dev If forward fails, ETH stays in contract and can be swept later
     */
    receive() external payable {
        (bool sent, ) = trader.call{value: msg.value}("");
        if (sent) {
            emit ReroutedEth(trader, msg.value);
        } else {
            emit EthForwardFailed(trader, msg.value);
        }
    }

    /**
     * @notice Attempts to forward received ETH to trader, non-reverting
     * @dev If forward fails, ETH stays in contract and can be swept later
     */
    fallback() external payable {
        (bool sent, ) = trader.call{value: msg.value}("");
        if (sent) {
            emit ReroutedEth(trader, msg.value);
        } else {
            emit EthForwardFailed(trader, msg.value);
        }
    }

    /**
     * @notice Allows trader to sweep any stuck tokens from the contract
     * @dev Handles both ETH and ERC20 tokens, but excludes USDC collateral
     * @param _token Address of token to sweep (address(0) for ETH)
     */
    function sweepToken(address _token) external onlyTrader {
        if (_token == address(usdc))
            revert StimpakErrors.CannotSweepCollateral();

        if (_token == address(0)) {
            // Sweep ETH
            uint256 balance = address(this).balance;
            if (balance > 0) {
                (bool sent, ) = trader.call{value: balance}("");
                if (!sent) revert StimpakErrors.EthTransferFailed();
                emit TokenSwept(address(0), trader, balance);
            }
        } else {
            // Sweep ERC20 token
            uint256 balance = IERC20(_token).balanceOf(address(this));
            if (balance > 0) {
                IERC20(_token).safeTransfer(trader, balance);
                emit TokenSwept(_token, trader, balance);
            }
        }
    }
}
