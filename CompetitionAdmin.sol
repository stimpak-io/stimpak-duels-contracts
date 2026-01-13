// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";
import "@openzeppelin/contracts-upgradeable/access/OwnableUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/utils/ReentrancyGuardUpgradeable.sol";
import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import "./interfaces/ISettings.sol";
import "./interfaces/ITrader.sol";
import "./interfaces/ICompetitionHub.sol";

/**
 * @title CompetitionAdmin
 * @dev Handles admin operations for competitions including GMX claiming functionality
 */
contract CompetitionAdmin is
    Initializable,
    OwnableUpgradeable,
    UUPSUpgradeable,
    ReentrancyGuardUpgradeable
{
    using SafeERC20 for IERC20;

    // ============ STATE VARIABLES ============

    ISettings public settings;
    ICompetitionHub public competitionHub;

    // ============ EVENTS ============

    event FundingFeesClaimedForTrader(
        uint256 indexed competitionId,
        address indexed participant,
        address[] markets,
        address[] tokens,
        address receiver,
        uint256[] amounts
    );

    event CollateralClaimedForTrader(
        uint256 indexed competitionId,
        address indexed participant,
        address[] markets,
        address[] tokens,
        uint256[] timeKeys,
        address receiver,
        uint256[] amounts
    );

    event BatchFundingFeesClaimed(
        uint256[] competitionIds,
        address[] participants,
        address[] markets,
        address[] tokens,
        address receiver,
        uint256 totalClaimed
    );

    event BatchCollateralClaimed(
        uint256[] competitionIds,
        address[] participants,
        address[] markets,
        address[] tokens,
        uint256[] timeKeys,
        address receiver,
        uint256 totalClaimed
    );

    // New events for enhanced batch operations
    event BatchCompetitionCancelled(
        uint256[] competitionIds,
        uint256 cancelledCount,
        address executor
    );

    event BatchCompetitionFinalized(
        uint256[] competitionIds,
        address[] winners,
        bool[] cancelled,
        address executor
    );

    event BatchCompetitionReenabled(
        uint256[] competitionIds,
        uint256 reenabledCount,
        address executor
    );

    event BatchCompetitionCheckAndCancel(
        uint256[] competitionIds,
        uint256 cancelledCount,
        address executor
    );

    event SponsorRefunded(
        uint256 indexed competitionId,
        address indexed sponsor,
        uint256 amount,
        address indexed refundTo
    );

    event CompetitionCancelled(uint256 indexed competitionId);

    modifier onlyAdmin() {
        require(
            settings.hasRole(settings.ADMIN_ROLE(), msg.sender),
            "Not admin"
        );
        _;
    }

    modifier onlyAdminOrManager() {
        require(
            settings.hasRole(settings.COMPETITION_MANAGER(), msg.sender) ||
                settings.hasRole(settings.ADMIN_ROLE(), msg.sender),
            "Not admin or manager"
        );
        _;
    }

    modifier onlyCompetitionCreator() {
        require(
            settings.hasRole(settings.ADMIN_ROLE(), msg.sender) ||
                settings.hasRole(settings.COMPETITION_MANAGER(), msg.sender) ||
                settings.hasRole(settings.COMPETITION_CREATOR(), msg.sender),
            "Not privileged"
        );
        _;
    }

    /// @custom:oz-upgrades-unsafe-allow constructor
    constructor() {
        _disableInitializers();
    }

    function initialize(
        address _settings,
        address _competitionHub
    ) public initializer {
        __Ownable_init_unchained(msg.sender);
        __UUPSUpgradeable_init_unchained();
        __ReentrancyGuard_init_unchained();

        require(_settings != address(0), "Invalid settings address");
        require(
            _competitionHub != address(0),
            "Invalid competition hub address"
        );

        settings = ISettings(_settings);
        competitionHub = ICompetitionHub(_competitionHub);
    }

    function _authorizeUpgrade(
        address newImplementation
    ) internal override onlyOwner {}

    /**
     * @dev Claims funding fees from GMX for a specific trader contract.
     * Only callable by admin role.
     *
     * @param _competitionId The competition ID
     * @param _participant The participant whose trader contract to use
     * @param _markets Array of market addresses
     * @param _tokens Array of token addresses
     * @param _receiver Address to receive the claimed fees
     * @return claimedAmounts Array of claimed amounts
     */
    function claimFundingFeesForTrader(
        uint256 _competitionId,
        address _participant,
        address[] memory _markets,
        address[] memory _tokens,
        address _receiver
    )
        external
        onlyAdminOrManager
        nonReentrant
        returns (uint256[] memory claimedAmounts)
    {
        // Get trader contract from competition hub
        address traderContract = competitionHub.getTraderContract(
            _competitionId,
            _participant
        );
        require(traderContract != address(0), "Trader contract not found");

        // Call the trader contract to claim funding fees
        claimedAmounts = ITrader(traderContract).claimFundingFees(
            _markets,
            _tokens,
            _receiver
        );

        emit FundingFeesClaimedForTrader(
            _competitionId,
            _participant,
            _markets,
            _tokens,
            _receiver,
            claimedAmounts
        );

        return claimedAmounts;
    }

    /**
     * @dev Claims collateral from GMX for a specific trader contract.
     * Only callable by admin role.
     *
     * @param _competitionId The competition ID
     * @param _participant The participant whose trader contract to use
     * @param _markets Array of market addresses
     * @param _tokens Array of token addresses
     * @param _timeKeys Array of time keys for collateral claims
     * @param _receiver Address to receive the claimed collateral
     * @return claimedAmounts Array of claimed amounts
     */
    function claimCollateralForTrader(
        uint256 _competitionId,
        address _participant,
        address[] memory _markets,
        address[] memory _tokens,
        uint256[] memory _timeKeys,
        address _receiver
    )
        external
        onlyAdminOrManager
        nonReentrant
        returns (uint256[] memory claimedAmounts)
    {
        require(
            _markets.length == _tokens.length &&
                _tokens.length == _timeKeys.length,
            "Arrays length mismatch"
        );
        require(_receiver != address(0), "Invalid receiver");

        // Get trader contract from competition hub
        address traderContract = competitionHub.getTraderContract(
            _competitionId,
            _participant
        );
        require(traderContract != address(0), "Trader contract not found");

        // Call the trader contract to claim collateral
        claimedAmounts = ITrader(traderContract).claimCollateral(
            _markets,
            _tokens,
            _timeKeys,
            _receiver
        );

        emit CollateralClaimedForTrader(
            _competitionId,
            _participant,
            _markets,
            _tokens,
            _timeKeys,
            _receiver,
            claimedAmounts
        );

        return claimedAmounts;
    }

    /**
     * @dev Batch claims funding fees from GMX for multiple trader contracts.
     * Optimized to accept trader addresses directly to avoid expensive competitionHub lookups.
     * Only callable by admin role.
     *
     * @param _traderContracts Array of trader contract addresses (from off-chain query)
     * @param _markets Array of market addresses to claim from
     * @param _tokens Array of token addresses to claim
     * @param _receiver Address to receive the claimed fees
     * @return totalClaimed Total amount claimed across all traders
     */
    function batchClaimFundingFees(
        address[] calldata _traderContracts,
        address[] calldata _markets,
        address[] calldata _tokens,
        address _receiver
    ) external onlyAdminOrManager nonReentrant returns (uint256 totalClaimed) {
        require(_receiver != address(0), "Invalid receiver");
        require(_traderContracts.length > 0, "No traders");
        require(_markets.length > 0, "No markets");
        require(_tokens.length > 0, "No tokens");

        unchecked {
            for (uint256 i; i < _traderContracts.length; ++i) {
                try
                    ITrader(_traderContracts[i]).claimFundingFees(
                        _markets,
                        _tokens,
                        _receiver
                    )
                returns (uint256[] memory amounts) {
                    for (uint256 j; j < amounts.length; ++j) {
                        totalClaimed += amounts[j];
                    }
                } catch {
                    // Continue with next trader if this one fails
                    continue;
                }
            }
        }

        emit BatchFundingFeesClaimed(
            new uint256[](_traderContracts.length), // Empty competitionIds array matching trader count
            new address[](_traderContracts.length), // Empty participants array matching trader count
            _markets,
            _tokens,
            _receiver,
            totalClaimed
        );

        return totalClaimed;
    }

    /**
     * @dev Batch claims collateral from GMX for multiple trader contracts.
     * Only callable by admin role.
     *
     * @param _competitionIds Array of competition IDs
     * @param _participants Array of participants whose trader contracts to use
     * @param _markets Array of market addresses
     * @param _tokens Array of token addresses
     * @param _timeKeys Array of time keys for collateral claims
     * @param _receiver Address to receive the claimed collateral
     * @return totalClaimed Total amount claimed across all traders
     */
    function batchClaimCollateral(
        uint256[] memory _competitionIds,
        address[] memory _participants,
        address[] memory _markets,
        address[] memory _tokens,
        uint256[] memory _timeKeys,
        address _receiver
    ) external onlyAdminOrManager nonReentrant returns (uint256 totalClaimed) {
        require(
            _competitionIds.length == _participants.length,
            "Arrays length mismatch"
        );
        require(
            _markets.length == _tokens.length &&
                _tokens.length == _timeKeys.length,
            "Arrays length mismatch"
        );
        require(_receiver != address(0), "Invalid receiver");

        for (uint256 i = 0; i < _competitionIds.length; i++) {
            try
                competitionHub.getTraderContract(
                    _competitionIds[i],
                    _participants[i]
                )
            returns (address traderContract) {
                if (traderContract == address(0)) continue; // Skip if no trader contract

                try
                    ITrader(traderContract).claimCollateral(
                        _markets,
                        _tokens,
                        _timeKeys,
                        _receiver
                    )
                returns (uint256[] memory amounts) {
                    for (uint256 j = 0; j < amounts.length; j++) {
                        totalClaimed += amounts[j];
                    }
                } catch {
                    // Continue with next trader if this one fails
                    continue;
                }
            } catch {
                // Continue if competition doesn't exist
                continue;
            }
        }

        emit BatchCollateralClaimed(
            _competitionIds,
            _participants,
            _markets,
            _tokens,
            _timeKeys,
            _receiver,
            totalClaimed
        );

        return totalClaimed;
    }

    /**
     * @dev Cancels a competition by an admin before it starts, refunding all participants.
     * Only callable by a competition manager.
     * @param _competitionId The ID of the competition to cancel.
     */
    function cancelCompetitionByAdmin(
        uint256 _competitionId
    ) external onlyAdminOrManager nonReentrant {
        // Get competition data (we only need to verify it exists)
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
            ,
            ,
            ,
            ,
            ,
            ,
            ,
            ,
            ,
            address proposer,
            ,
            ,
            ,
            ,

        ) = competitionHub.getCompetitionData(_competitionId);

        require(proposer != address(0), "Competition does not exist");

        // Finalize as cancelled
        competitionHub.cancelCompetition(_competitionId);

        emit CompetitionCancelled(_competitionId);
    }

    /**
     * @dev Updates the settings contract address
     * Only callable by owner
     */
    function updateSettings(address _settings) external onlyAdmin {
        require(_settings != address(0), "Invalid settings address");
        settings = ISettings(_settings);
    }

    /**
     * @dev Updates the competition hub contract address
     * Only callable by owner
     */
    function updateCompetitionHub(address _competitionHub) external onlyAdmin {
        require(
            _competitionHub != address(0),
            "Invalid competition hub address"
        );
        competitionHub = ICompetitionHub(_competitionHub);
    }

    /**
     * @dev Creates a deathmatch competition as admin (without joining or transferring funds)
     * Only callable by admin or competition manager
     * @param _market Market address for trading
     * @param _collateralAmount Collateral amount required
     * @param _startTime Competition start time
     * @param _endTime Competition end time
     * @param _buyInAmount Buy-in amount required
     * @param _buyInToken Buy-in token address
     * @param _minParticipants Minimum participants required
     * @param _maxParticipants Maximum participants allowed
     * @param _title Competition title
     * @param _numWinners Number of winners (1-3)
     * @param _prizeShares Prize shares in basis points for each winner position
     */
    function createAdminDeathmatchCompetition(
        address _market,
        uint256 _collateralAmount,
        uint256 _startTime,
        uint256 _endTime,
        uint256 _buyInAmount,
        address _buyInToken,
        uint256 _minParticipants,
        uint256 _maxParticipants,
        bytes32 _title,
        uint8 _numWinners,
        uint16[3] calldata _prizeShares
    ) external onlyCompetitionCreator nonReentrant {
        competitionHub.createAdminDeathmatchCompetition(
            _market,
            _collateralAmount,
            _startTime,
            _endTime,
            _buyInAmount,
            _buyInToken,
            _minParticipants,
            _maxParticipants,
            _title,
            msg.sender,
            _numWinners,
            _prizeShares
        );
    }

    /**
     * @dev Sets a competition title (Admin only)
     * Allows admins to set titles without paying fees
     * @param _competitionId Competition ID to set title for
     * @param _title Title to set (bytes32)
     */
    function setCompetitionTitle(
        uint256 _competitionId,
        bytes32 _title
    ) external onlyAdminOrManager {
        competitionHub.setCompetitionTitle(_competitionId, _title);

        emit CompetitionTitleSet(_competitionId, _title, msg.sender);
    }

    /**
     * @dev Event emitted when an admin sets a competition title
     */
    event CompetitionTitleSet(
        uint256 indexed competitionId,
        bytes32 indexed title,
        address indexed admin
    );
}
