# 🥷 MortalCoin - PvP DeFi Trading Battle Arena 

<div align="center">

[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)
[![Solidity](https://img.shields.io/badge/Solidity-%5E0.8.13-blue)](https://docs.soliditylang.org/)
[![Built with Foundry](https://img.shields.io/badge/Built%20with-Foundry-black)](https://book.getfoundry.sh/)
[![HyperHack](https://img.shields.io/badge/Hyperion-HyperHack-purple)](https://forum.ceg.vote/c/hyperion/hyperhack/44)

**⚔️ Where traders duel to the death. Only one survives. ⚔️**

### 🔗 Quick Links

[🎮 Play Now](https://stage.mortalcoin.app/) • [🌐 Website](https://mortalcoin.app/) • [📄 Whitepaper](https://docs.mortalcoin.app/) • [🛠️ CLI Tool](https://github.com/MortalCoin/mortalcoin-evm-cli) • [🤖 DEX Bot](https://github.com/MortalCoin/hyperion-dex-bot)

---

[Features](#features) • [How It Works](#how-it-works) • [Quick Start](#quick-start) • [Deployment](#deployment) • [Architecture](#architecture) • [Security](#security)

</div>

---

## 🎮 Overview

MortalCoin is a revolutionary Web3 trading game where players battle using real cryptocurrencies as their fighters. This repository contains the **smart contracts** that power the decentralized PvP trading battles in the Web3 version of MortalCoin.

### MortalCoin Game Overview

- **[MortalCoin Game](https://stage.mortalcoin.app/)** – The interface for MortalCoin, where players engage in decentralized PvP trading battles using real cryptocurrencies. This frontend connects directly to the smart contracts in this repository and a utility backend layer.

- **MortalCoin Smart Contracts (This Repo)** – Core contracts that enable fully trustless PvP battles, where players stake ETH and compete to win the entire pot.

### How It Works

Two players enter a duel by staking equal amounts of ETH and choosing long or short positions on Uniswap V2 token prices. After 60 seconds, the smart contract determines the winner based on real market data — the player with the better prediction takes all (minus protocol fees).>

Think of it as **"Mortal Kombat meets DeFi Trading"** — a fast-paced, head-to-head battle where strategy, speed, and real crypto are on the line.

## ✨ Smart Contract Features

- **🤺 Real ETH Stakes** - Players bet actual ETH, not virtual currency
- **💰 Winner Takes All** - Entire pot goes to the player with better price prediction
- **🔒 Commit-Reveal Mechanism** - Positions are hashed to prevent copying and ensure fairness
- **⏱️ 60-Second Trading Window** - Quick, intense battles with fixed duration
- **🏊 Multi-Pool Support** - Use any whitelisted Uniswap V2 pool for price discovery
- **✅ EIP-712 Signatures** - Cryptographically secure game joining mechanism
- **📊 Automated PnL Calculation** - Smart contract calculates profit/loss based on real pool prices
- **🛡️ Player Protection** - Can only participate in one game at a time
- **💸 Protocol Fees** - 1% fee on winnings for sustainability

## 🎯 How the On-Chain Battle Works

### Smart Contract Game Flow

![MortalCoin Game Flow](assets/game_sequence.png)

### Brief Game Mechanics

1. **Game Creation**  
   - Player 1 calls `createGame` on the smart contract and stakes any amount of ETH  
   - Chooses a Uniswap V2 pool (e.g., ETH/USDC) for price tracking  
   - The utility backend is notified to facilitate P2P matching  
   - Player 1 receives a game ID and a signature to share

2. **Game Joining**  
   - Player 2 requests to join via the backend  
   - Backend forwards the request to Player 1 and returns a signed EIP-712 object to Player 2  
   - Player 2 calls `joinGame` with the exact same ETH stake and the signature  
   - A 60-second battle timer starts immediately

3. **Position Opening**  
   - Both players secretly choose Long or Short  
   - Positions are committed on-chain using a hash (commit-reveal scheme)  
   - The opening price is recorded from the selected Uniswap V2 pool

4. **Battle Resolution**  
   - After 60 seconds, players call `finishGame` to reveal their positions  
   - Smart contract calculates profit/loss (PnL) based on price movement  
   - Long gains if the price increased; Short gains if the price decreased  
   - If players fail to reveal, the backend watcher calls `forceFinish` using its key and known position nonces

5. **Winner Takes All**  
   - Player with the higher PnL wins the full pot (2x the stake minus a 1% protocol fee)  
   - If PnLs are equal, both players are refunded their stakes

## 🚀 Quick Start

### Prerequisites

- [Foundry](https://book.getfoundry.sh/getting-started/installation) installed
- Node.js 16+ (for frontend integration)
- Git

### Development Tools

- **[MortalCoin CLI](https://github.com/MortalCoin/mortalcoin-evm-cli)** - Command-line interface for interacting with smart contracts
- **[Hyperion DEX Bot](https://github.com/MortalCoin/hyperion-dex-bot)** - Utility bot providing price movement in Uniswap V2 pools on testnet

### Installation

```bash
# Clone the repository
git clone https://github.com/your-username/mortalcoin-evm.git
cd mortalcoin-evm

# Install dependencies
forge install

# Build contracts
forge build

# Run tests
forge test
```

### Local Development

```bash
# Start local Anvil node
anvil

# Deploy contracts locally
forge script script/GameContract.s.sol:GameContractScript --rpc-url http://localhost:8545 --broadcast

# Run tests with gas reporting
forge test --gas-report
```

## 📦 Deployment

### Deploy to Hyperion Testnet

```bash
# Set environment variables
export RPC_URL="https://rpc.hyperion-testnet.xyz"
export PRIVATE_KEY="your-private-key"
export BACKEND_ADDRESS="your-backend-signer-address"

# Deploy
forge script script/GameContract.s.sol:GameContractScript \
    --rpc-url $RPC_URL \
    --private-key $PRIVATE_KEY \
    --broadcast \
    --verify
```

### Post-Deployment Setup

1. **Whitelist Trading Pools**
   ```solidity
   gameContract.addPoolToWhitelist(poolAddress, StableToken.Token0);
   ```

2. **Configure Backend Signer**
   ```solidity
   gameContract.updateBackendAddress(newBackendAddress);
   ```

## 🏗️ Architecture

### Smart Contracts

```
src/
├── GameContract.sol      # Main game logic contract
test/
├── GameContract.t.sol    # Comprehensive test suite
├── CancelGame.t.sol      # Game cancellation tests
├── interfaces/           # Uniswap V2 interfaces
└── mocks/               # Test helpers
```

### Core Components

#### GameContract.sol
- **Game Management**: Creation, joining, cancellation, and finalization
- **Position Tracking**: Commit-reveal pattern for fair gameplay
- **PnL Calculation**: Real-time profit/loss based on Uniswap prices
- **Fee System**: Protocol fee collection on winnings
- **Access Control**: Owner functions and backend authorization

### Key Data Structures

```solidity
struct Game {
    uint256 betAmount;
    address player1;
    address player2;
    GameState state;
    Position player1Position;
    Position player2Position;
    int256 player1Pnl;
    int256 player2Pnl;
}

struct Position {
    uint256 openingPrice;
    bytes32 hashedDirection;
    PositionState state;
}
```

## 🔐 Security

### Security Features

- **EIP-712 Typed Signatures**: Secure game joining mechanism
- **Commit-Reveal Pattern**: Prevents front-running and position copying
- **Access Controls**: Owner-only functions for critical operations
- **State Validation**: Comprehensive checks for all game state transitions
- **Reentrancy Protection**: Safe ETH transfers

### Audits

⚠️ **This contract has not been audited. Use at your own risk.**

## 🧪 Testing

```bash
# Run all tests
forge test

# Run specific test file
forge test --match-path test/GameContract.t.sol

# Run with verbosity
forge test -vvvv

# Gas optimization testing
forge test --gas-report
```

## 🛠️ Development Tools

### MortalCoin CLI
The **[MortalCoin CLI](https://github.com/MortalCoin/mortalcoin-evm-cli)** provides a command-line interface for interacting with the smart contracts. It demonstrates how to:

- Create games with specified bet amounts and pool addresses
- Join existing games using EIP-712 signatures
- Post and close positions with proper validation
- Finish games and force-finish when needed
- Validate transaction execution and extract event data

### Hyperion DEX Bot
The **[Hyperion DEX Bot](https://github.com/MortalCoin/hyperion-dex-bot)** is a utility bot that provides realistic price movement in Uniswap V2 pools on testnet. This ensures:

- Realistic market conditions for testing
- Price movement when mainnet liquidity isn't available
- Proper testing environment for the smart contracts
- Simulated trading activity in testnet pools

## 📄 License

This project is licensed under the MIT License - see the [LICENSE](LICENSE) file for details.

## 📞 Contact

- **Telegram**: [@bladerunnerxxx](https://t.me/bladerunnerxxx)
- **Email**: tony@mortalcoin.app
- **Twitter/X**: [Follow us for updates](https://twitter.com/themortalcoin)

## 🌟 Acknowledgments

- Built for [Hyperion HyperHack](https://forum.ceg.vote/c/hyperion/hyperhack/44)
- Powered by [Foundry](https://book.getfoundry.sh/)
- Integrates with [Uniswap V2](https://uniswap.org/)

---

<div align="center">

<br><br>

<strong>⚔️ May the best trader survive! ⚔️</strong>

<br><br>

Copyright © 2025 MortalCoin devs

</div>