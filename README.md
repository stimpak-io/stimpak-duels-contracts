# Stimpak Duels Contracts

<p align="center">
  <strong>On-chain trading competitions powered by GMX V2</strong>
</p>

<p align="center">
  <a href="#overview">Overview</a> •
  <a href="#architecture">Architecture</a> •
  <a href="#contracts">Contracts</a> •
  <a href="#competition-types">Competition Types</a> •
  <a href="#getting-started">Getting Started</a> •
  <a href="#security">Security</a>
</p>

---

## Overview

Stimpak Duels is a decentralized trading competition protocol built on top of GMX V2. It enables users to participate in head-to-head (H2H) duels and multi-participant deathmatch competitions, trading perpetual futures with real stakes.

### Key Features

- **🎯 Head-to-Head Competitions**: 1v1 trading battles with customizable parameters
- **⚔️ Deathmatch Mode**: Multi-participant tournaments with configurable winner payouts
- **💰 Flexible Buy-ins**: Support for multiple ERC-20 tokens as buy-in currencies
- **🏆 Multi-Winner Support**: Up to 3 winners with customizable prize distribution
- **🔒 Protected Competitions**: Signature-verified private competitions
- **💸 Sponsorship System**: Third-party prize pool contributions
- **📊 Full GMX V2 Integration**: Access to all GMX perpetual markets

## Architecture

```
┌─────────────────────────────────────────────────────────────────┐
│                         STIMPAK DUELS                           │
├─────────────────────────────────────────────────────────────────┤
│                                                                 │
│  ┌─────────────┐    ┌─────────────┐    ┌─────────────────────┐ │
│  │   Settings  │◄───│ Competition │───►│    GameLogic        │ │
│  │             │    │     Hub     │    │                     │ │
│  └─────────────┘    └──────┬──────┘    └─────────────────────┘ │
│                            │                                    │
│                            │ deploys via beacon                 │
│                            ▼                                    │
│  ┌─────────────┐    ┌─────────────┐    ┌─────────────────────┐ │
│  │   Reader    │    │   Trader    │───►│    GMX V2           │ │
│  │             │    │  (per user) │    │  Exchange Router    │ │
│  └─────────────┘    └─────────────┘    └─────────────────────┘ │
│                            │                                    │
│  ┌─────────────┐    ┌─────────────┐                            │
│  │Competition  │    │   Trader    │                            │
│  │   Admin     │    │   Beacon    │                            │
│  └─────────────┘    └─────────────┘                            │
│                                                                 │
└─────────────────────────────────────────────────────────────────┘
```

## Contracts

### Core Contracts

| Contract | Description |
|----------|-------------|
| **CompetitionHub.sol** | Central hub managing competition lifecycle - creation, joining, finalization, and prize distribution |
| **GameLogic.sol** | Handles game rules, EIP-712 signature verification, and competition validation logic |
| **Trader.sol** | Individual trading contract deployed per participant, interfaces directly with GMX V2 |
| **Settings.sol** | Global configuration including fees, minimums, accepted tokens/markets, and admin roles |
| **Reader.sol** | Read-only interface for querying competition and position data |
| **CompetitionAdmin.sol** | Administrative operations for batch management and GMX fee claiming |
| **TraderBeacon.sol** | Beacon proxy pattern for upgradeable Trader contracts |

### Libraries

| Library | Description |
|---------|-------------|
| **PoolUtils.sol** | Prize pool and fee calculation utilities |
| **StimpakErrors.sol** | Centralized custom error definitions |

### Interfaces

The `interfaces/` directory contains all contract interfaces including:
- `ICompetitionHub.sol` - Competition hub interface
- `IGameLogic.sol` - Game logic interface
- `ISettings.sol` - Settings interface
- `ITrader.sol` - Trader contract interface
- `IReader.sol` - Reader interface
- `GMX/` - GMX V2 interface definitions

## Competition Types

### Head-to-Head (H2H)

1v1 trading competitions with the following flow:

```
Proposer creates H2H → Opponent accepts → Buffer period → Competition starts → Trading period → Winner determined
```

**Parameters:**
- `collateralAmount`: Trading capital for each participant
- `buyInAmount`: Entry fee (winner takes all)
- `duration`: Competition length
- `buffer`: Delay before start after opponent joins
- `expirationDuration`: Time for opponent to accept

### Deathmatch

Multi-participant tournaments supporting 2-100+ participants:

```
Creator opens registration → Participants join → Min threshold met → Competition starts → Trading period → Winners ranked
```

**Features:**
- Configurable min/max participants
- Multi-winner support (1-3 winners)
- Customizable prize distribution (e.g., 60%/30%/10%)
- Sponsorship contributions

## Competition States

```
Pending → RegistrationOpen → Active → Ended → Finalized
                                   ↘ Cancelled
                                   ↘ Elapsed (H2H only)
                                   ↘ NoContest
```

| Status | Description |
|--------|-------------|
| `Pending` | H2H proposed, awaiting opponent |
| `RegistrationOpen` | Deathmatch accepting participants |
| `Active` | Competition in progress, trading enabled |
| `Ended` | Time elapsed, awaiting finalization |
| `Finalized` | Winners determined, prizes distributed |
| `Cancelled` | Competition cancelled, refunds available |
| `Elapsed` | H2H expired without opponent |
| `NoContest` | Ended without valid trades/positions |

## Trading Features

Each participant receives a dedicated **Trader** contract that supports:

### Order Types
- **Market Orders**: Immediate execution at current price
- **Limit Orders**: Execute when price reaches target
- **Stop Orders**: Execute when price breaks through level
- **Take Profit / Stop Loss**: Conditional exit orders

### Position Management
- Long and short positions
- Adjustable leverage via GMX V2
- Multiple positions per competition
- Automatic liquidation handling

### GMX V2 Integration
- Direct integration with GMX Exchange Router
- Callback support for order execution tracking
- Funding fee and collateral claiming
- All GMX V2 perpetual markets supported

## Fee Structure

| Fee Type | Description |
|----------|-------------|
| **Platform Fee** | Percentage of buy-in (configurable, max 15%) |
| **Sponsor Fee** | Fee on sponsorship contributions |
| **Title Fee** | Optional fee for custom competition titles |

## Access Control

The protocol uses OpenZeppelin's `AccessControl` with the following roles:

| Role | Permissions |
|------|-------------|
| `ADMIN_ROLE` | Full administrative access, settings management |
| `COMPETITION_MANAGER` | Competition management, finalization |
| `COMPETITION_CREATOR` | Create official/sponsored competitions |

## Security

### Audits

- **Cyfrin Audit** - December 2024 (v2.1) - See `Audit Results/`

### Security Features

- **UUPS Upgradeable**: All core contracts are upgradeable with owner-only authorization
- **Reentrancy Protection**: All state-changing functions protected
- **EIP-712 Signatures**: Secure off-chain authorization for joins and accepts
- **Nonce Management**: Replay attack prevention
- **Order Validation**: GMX order key tracking and verification
- **Sweep Protection**: Guards against front-running attacks on GMX OrderVault

## Getting Started

### Prerequisites

- Solidity ^0.8.0
- OpenZeppelin Contracts (upgradeable)
- GMX V2 contracts deployed on target chain

### Deployment Order

1. Deploy `Settings` with initial configuration
2. Deploy `Trader` implementation
3. Deploy `TraderBeacon` with Trader implementation
4. Deploy `Reader`
5. Deploy `GameLogic`
6. Deploy `CompetitionHub`
7. Deploy `CompetitionAdmin`
8. Configure Settings with deployed addresses

### Network Support

Designed for deployment on networks with GMX V2:
- Arbitrum One
- Arbitrum Sepolia (testnet)

## Contract Interactions

### Creating a H2H Competition

```solidity
competitionHub.proposeHeadToHeadCompetition(
    market,              // GMX market address
    collateralAmount,    // Trading collateral (USDC)
    buyInAmount,         // Entry fee
    buyInToken,          // Buy-in token address
    buffer,              // Buffer before start
    duration,            // Competition length
    expirationDuration,  // Time for opponent to accept
    isProtected,         // Require signature to join
    title                // Optional title (bytes32)
);
```

### Joining a Competition

```solidity
// For open competitions
competitionHub.joinCompetition(competitionId);

// For protected competitions (requires signature)
competitionHub.joinCompetitionWithSignature(
    competitionId,
    expiration,
    signature
);
```

### Trading

```solidity
// Open a position
trader.openPosition(
    collateralAmount,    // Collateral for position
    acceptablePrice,     // Slippage protection
    size,                // Position size in USD
    collateral,          // Collateral delta
    isLong,              // Long or short
    triggerPrice,        // 0 for market, >0 for limit/stop
    isStopOrder          // True for stop orders
);

// Close position
trader.closePosition(
    size,
    acceptablePrice,
    isLong
);
```

## License

MIT License - see [LICENSE](LICENSE)

---

<p align="center">
  <strong>Built for competitive traders 🏆</strong>
</p>
