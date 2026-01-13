// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

/**
 * @title StimpakErrors
 * @notice Library containing all custom errors for Stimpak Duels contracts
 * @dev Centralizes error definitions for consistency and smaller bytecode
 */
library StimpakErrors {
    // ============ AUTHORIZATION ERRORS ============
    error OnlyAdmin();
    error NotAdmin();
    error OnlyTrader();
    error OnlyTraderOrHub();
    error OnlyHub();
    error OnlyGmxHandler();
    error OnlyCompetitionHub();
    error OnlyCompetitionHubOrTrader();
    error OnlyHubOrTrader();
    error NotAuthorized();

    // ============ VALIDATION ERRORS ============
    error InvalidHub();
    error InvalidTrader();
    error InvalidSettings();
    error InvalidSettingsAddress();
    error InvalidCompetitionHubAddress();
    error InvalidLiquidationAccount();
    error InvalidOrderKey();
    error InvalidOrderKeyParam();
    error InvalidAmount();
    error InvalidTokenAddress();
    error InvalidMarketAddress();
    error InvalidReceiver();
    error InvalidCompetitionId();
    error InvalidRouter();
    error InvalidOrderVault();
    error InvalidRoleStore();
    error UntrackedFundsInOrderVault();

    // ============ STATE ERRORS ============
    error AlreadyInitialized();
    error AlreadyAccepted();
    error AlreadyJoined();
    error AlreadyStarted();
    error AlreadyCancelled();
    error AlreadyFinalized();
    error AlreadyWithdrawn();
    error Cancelled();
    error Finalized();
    error InvalidStatus();
    error NotActive();
    error NotPending();
    error NotCancelled();
    error NotNoContest();
    error NotCancelledOrNoContest();
    error NotParticipant();
    error NotFound();
    error CompetitionNotFound();

    // ============ COMPETITION ERRORS ============
    error Paused();
    error CreationPaused();
    error EmptyTitle();
    error TitleTooLong();
    error Expired();
    error CannotAcceptOwn();
    error CompetitionFull();
    error NotOpenForRegistration();
    error NotOpenForSponsorship();
    error BufferNotElapsed();
    error TraderAlreadyDeployed();
    error CannotCancelActive();
    error CannotCancelMultiParticipant();
    error CannotChangeAfterStart();
    error OnlyH2HRenewals();
    error MustBePending();
    error MustBeElapsed();
    error MustHaveOneParticipant();

    // ============ MULTI-WINNER ERRORS ============
    error InvalidWinnerCount();
    error InvalidPrizeShares();
    error WinnersArrayMismatch();
    error DuplicateWinner();
    error WinnerNotParticipant();

    // ============ PARAMETER VALIDATION ERRORS ============
    error AmountZero();
    error AmountMustBePositive();
    error CollateralBelowMinimum();
    error BuyInBelowMinimum();
    error MarketNotAccepted();
    error BuyInTokenNotAccepted();
    error TokenNotAccepted();
    error DurationBelowMinimum();
    error DurationAboveMaximum();
    error DurationTooShort();
    error BufferOutOfRange();
    error BufferTooShort();
    error BufferTooLong();
    error ExpiryTooShort();
    error ExpiryTooLong();
    error ExpirationTooShort();
    error ExpirationTooLong();
    error TooManyParticipants();
    error MinParticipantsBelowMinimum();
    error MaxParticipantsBelowMin();
    error EndTimeBeforeStartTime();
    error StartTimeInPast();
    error CollateralAmountZero();
    error SizeZero();
    error CollateralZero();
    error InvalidAcceptablePrice();
    error StopOrderRequiresTriggerPrice();

    // ============ SIGNATURE ERRORS ============
    error SignatureExpired();
    error InvalidSignature();

    // ============ FUNDING ERRORS ============
    error InsufficientCollateral();
    error ExceedsAvailable();
    error ExceedsBalance();
    error ExceedsAvailableCollateral();
    error NoSponsorshipFound();

    // ============ ORDER ERRORS ============
    error OrderFailed();
    error ConditionalOrderFailed();
    error NoOrdersEnabled();
    error InsufficientExecutionFee();
    error AllOrdersMustSucceed();
    error MaxConditionalOrders();
    error InternalOnly();

    // ============ TRANSFER ERRORS ============
    error EthTransferFailed();
    error ArrayLengthMismatch();
    error ArraysLengthMismatch();
    error EmptyArrays();

    // ============ SETTINGS ERRORS ============
    error FeeTooHigh();
    error FeeExceedsMaximum();
    error FeePercentageExceedsMaximum();
    error MinCollateralMustBePositive();
    error MinDurationMustBePositive();
    error MinDurationMustBeLessThanMax();
    error MaxDurationMustBeGreaterThanMin();
    error MinParticipantsMustBeAtLeastTwo();
    error MaxMustBeZeroOrGreaterThanMin();
    error H2HExpirationMustBeAtLeastOneHour();
    error MinAmountMustBePositive();
    error MinBufferMustBePositive();
    error MinBufferMustBeLessThanMax();
    error MaxBufferMustBeGreaterThanMin();
    error MinExpiryMustBePositive();
    error MinExpiryMustBeLessThanMax();
    error MaxExpiryMustBeGreaterThanMin();

    // ============ TRADER ERRORS ============
    error CallerNotTraderContract();
    error InvalidTraderContract();
    error CannotSweepCollateral();
}
