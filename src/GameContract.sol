// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.13;

import {Ownable} from "lib/openzeppelin-contracts/contracts/access/Ownable.sol";
import {ECDSA} from "lib/openzeppelin-contracts/contracts/utils/cryptography/ECDSA.sol";
import {MessageHashUtils} from "lib/openzeppelin-contracts/contracts/utils/cryptography/MessageHashUtils.sol";
import {EIP712} from "lib/openzeppelin-contracts/contracts/utils/cryptography/EIP712.sol";
import {IUniswapV2Pair} from "../test/interfaces/IUniswapV2Pair.sol";

error PreviousGameAlreadyCreated();
error PoolNotWhitelisted();
error GameNotInCreatedState();
error GameNotInStartedState();
error InvalidBetAmount();
error InvalidSignature();
error SignatureExpired();
error PlayerNotInGame();
error PositionAlreadyOpen();
error PositionNotOpen();
error InvalidHashedDirection();
error GameNotYetEnded();
error GameAlreadyEnded();
error NotBackendCaller();
error PlayerAlreadyInGame();
error ZeroFeesToCollect();
error FeeTransferFailed();

contract GameContract is Ownable, EIP712 {
    event GameCreated(uint256 indexed gameId, address indexed player1, address pool, uint256 betAmount);
    event GameStarted(uint256 indexed gameId, address indexed player2, address pool);
    event GameCancelled(uint256 indexed gameId, address indexed player1, uint256 betAmount);
    event PositionPosted(
        uint256 indexed gameId,
        address indexed player,
        address indexed pool,
        uint256 openingPrice,
        bytes32 hashedDirection
    );
    event PositionClosed(
        uint256 indexed gameId,
        address indexed player,
        address indexed pool,
        uint256 openingPrice,
        uint256 closingPrice,
        Direction direction,
        int256 pnl
    );
    event GameFinished(uint256 indexed gameId, address indexed winner, int256 player1Pnl, int256 player2Pnl);
    event FeesWithdrawn(uint256 amount);

    enum GameState {
        NotCreated,
        Created,
        Started,
        Finished,
        Cancelled
    }

    enum PositionState {
        Closed,
        Open
    }

    enum Direction {
        Long,
        Short
    }

    enum StableToken {
        Token0,
        Token1
    }

    enum PlayerRole {
        None,
        Creator,
        Participant
    }

    struct Position {
        uint256 openingPrice;
        bytes32 hashedDirection;
        PositionState state;
    }

    struct Game {
        uint256 betAmount;
        address player1;
        uint32 gameEndTimestamp;
        address player1Pool;
        address player2;
        address player2Pool;
        GameState state;
        Position player1Position;
        Position player2Position;
        int256 player1Pnl;
        int256 player2Pnl;
    }

    mapping(uint256 => Game) public games;
    uint256 public currentGameId;
    uint256 public activeGames;

    uint256 public feeBps;
    uint256 public collectedFees;

    // Player tracking map to check if an address is in a game
    struct PlayerGameInfo {
        bool inGame;
        uint256 gameId;
        PlayerRole role;
    }

    mapping(address => PlayerGameInfo) public playerGameInfo;

    struct PoolInfo {
        bool isWhitelisted;
        StableToken stableToken;
    }

    mapping(address => PoolInfo) public poolAddressWhitelist;
    address public backendAddress;

    constructor(address initialBackendAddress) Ownable(msg.sender) EIP712("MortalCoin", "1") {
        backendAddress = initialBackendAddress;
        // default fee is 1 percent
        feeBps = 100;
    }

    function updateBackendAddress(address newBackendAddress) public onlyOwner {
        backendAddress = newBackendAddress;
    }

    function addPoolToWhitelist(address poolAddress, StableToken stableToken) public onlyOwner {
        poolAddressWhitelist[poolAddress] = PoolInfo({isWhitelisted: true, stableToken: stableToken});
    }

    function removePoolFromWhitelist(address poolAddress) public onlyOwner {
        poolAddressWhitelist[poolAddress].isWhitelisted = false;
    }

    function isPoolWhitelisted(address poolAddress) public view returns (bool) {
        return poolAddressWhitelist[poolAddress].isWhitelisted;
    }

    function getPoolStableToken(address poolAddress) public view returns (StableToken) {
        return poolAddressWhitelist[poolAddress].stableToken;
    }

    function createGame(address pool) public payable returns (uint256) {
        uint256 currentId = currentGameId;
        if (games[currentId].state != GameState.NotCreated) revert PreviousGameAlreadyCreated();
        if (!isPoolWhitelisted(pool)) revert PoolNotWhitelisted();

        // Check if player is already in a game
        if (playerGameInfo[msg.sender].inGame) revert PlayerAlreadyInGame();

        games[currentId] = Game({
            betAmount: msg.value,
            player1: msg.sender,
            gameEndTimestamp: 0,
            player1Pool: pool,
            player2: address(0),
            player2Pool: address(0),
            state: GameState.Created,
            player1Position: Position({openingPrice: 0, hashedDirection: bytes32(0), state: PositionState.Closed}),
            player2Position: Position({openingPrice: 0, hashedDirection: bytes32(0), state: PositionState.Closed}),
            player1Pnl: 0,
            player2Pnl: 0
        });

        // Track that player is now in a game as creator
        playerGameInfo[msg.sender] = PlayerGameInfo({inGame: true, gameId: currentId, role: PlayerRole.Creator});

        emit GameCreated(currentId, msg.sender, pool, msg.value);

        currentGameId++;

        return (currentId);
    }

    function cancelGame(uint256 gameId) public {
        Game storage game = games[gameId];

        // Validate that game is in created state
        if (game.state != GameState.Created) revert GameNotInCreatedState();

        // Validate that the function is called by player1
        if (msg.sender != game.player1) revert PlayerNotInGame();

        // Set game state to Cancelled
        game.state = GameState.Cancelled;

        // Set playerGameInfo inGame to false for the player address
        playerGameInfo[game.player1].inGame = false;

        // Transfer the bet back to player1
        payable(game.player1).transfer(game.betAmount);

        // Emit GameCancelled event
        emit GameCancelled(gameId, game.player1, game.betAmount);
    }

    function joinGame(uint256 gameId, address pool, uint256 signatureExpiration, bytes memory player1Signature)
        public
        payable
    {
        Game storage game = games[gameId];

        if (game.state != GameState.Created) revert GameNotInCreatedState();

        if (!isPoolWhitelisted(pool)) revert PoolNotWhitelisted();

        if (msg.value != game.betAmount) revert InvalidBetAmount();

        if (block.timestamp >= signatureExpiration) revert SignatureExpired();

        // Check if player is already in a game
        if (playerGameInfo[msg.sender].inGame) revert PlayerAlreadyInGame();

        bytes32 structHash = keccak256(
            abi.encode(
                keccak256("JoinGame(uint256 gameId,address player2,uint256 signatureExpiration)"),
                gameId,
                msg.sender,
                signatureExpiration
            )
        );
        bytes32 digest = _hashTypedDataV4(structHash);
        address recoveredSigner = ECDSA.recover(digest, player1Signature);

        if (recoveredSigner != game.player1) revert InvalidSignature();

        game.gameEndTimestamp = uint32(block.timestamp + 60);
        game.player2 = msg.sender;
        game.player2Pool = pool;
        game.state = GameState.Started;

        // Track that player is now in a game as participant
        playerGameInfo[msg.sender] = PlayerGameInfo({inGame: true, gameId: gameId, role: PlayerRole.Participant});
        activeGames += 1;

        emit GameStarted(gameId, msg.sender, pool);
    }

    function postPosition(uint256 gameId, bytes32 hashedDirection, bytes memory backendSignature) public {
        Game storage game = games[gameId];

        if (game.state != GameState.Started) revert GameNotInStartedState();

        if (block.timestamp > game.gameEndTimestamp) revert GameAlreadyEnded();

        bool isPlayer1 = msg.sender == game.player1;
        bool isPlayer2 = msg.sender == game.player2;
        if (!isPlayer1 && !isPlayer2) revert PlayerNotInGame();

        Position storage position;
        address pool;
        if (isPlayer1) {
            position = game.player1Position;
            pool = game.player1Pool;
        } else {
            position = game.player2Position;
            pool = game.player2Pool;
        }

        if (position.state != PositionState.Closed) revert PositionAlreadyOpen();

        bytes32 structHash = keccak256(
            abi.encode(
                keccak256("PostPosition(uint256 gameId,address player,bytes32 hashedDirection)"),
                gameId,
                msg.sender,
                hashedDirection
            )
        );
        bytes32 digest = _hashTypedDataV4(structHash);
        address recoveredSigner = ECDSA.recover(digest, backendSignature);

        if (recoveredSigner != backendAddress) revert InvalidSignature();

        uint256 openingPrice = _calculatePrice(pool);

        position.openingPrice = openingPrice;
        position.hashedDirection = hashedDirection;
        position.state = PositionState.Open;

        // Emit event
        emit PositionPosted(gameId, msg.sender, pool, openingPrice, hashedDirection);
    }

    // Internal function to calculate price based on pool reserves and stable token
    function _calculatePrice(address pool) internal view returns (uint256) {
        IUniswapV2Pair pairContract = IUniswapV2Pair(pool);
        (uint112 reserve0, uint112 reserve1,) = pairContract.getReserves();

        StableToken stableToken = getPoolStableToken(pool);

        if (stableToken == StableToken.Token0) {
            // If token0 is stable, divide token0 by token1
            return uint256(reserve0) * 1e18 / uint256(reserve1);
        } else {
            // If token1 is stable, divide token1 by token0
            return uint256(reserve1) * 1e18 / uint256(reserve0);
        }
    }

    // Internal function to handle position closing logic
    function _closePosition(
        uint256 gameId,
        Direction direction,
        uint256 nonce,
        address player,
        Position storage position,
        address pool
    ) internal returns (int256) {
        // Validate that keccak256 hash of gameId + direction + nonce is equal to hashedDirection
        bytes32 calculatedHash = keccak256(abi.encode(gameId, direction, nonce));
        if (calculatedHash != position.hashedDirection) revert InvalidHashedDirection();

        // Calculate current price in the pool
        uint256 closingPrice = _calculatePrice(pool);

        // Calculate PnL in basis points
        // Either token0 or token1 can be the stable token, as specified in the poolAddressWhitelist
        int256 pnl;
        if (direction == Direction.Long) {
            // For Long positions, profit when price increases
            // Calculate: (closingPrice - openingPrice) * 10000 / openingPrice
            if (closingPrice > position.openingPrice) {
                pnl = int256((closingPrice - position.openingPrice) * 10000 / position.openingPrice);
            } else {
                pnl = -int256((position.openingPrice - closingPrice) * 10000 / position.openingPrice);
            }
        } else {
            // For Short positions, profit when price decreases
            // Calculate: (openingPrice - closingPrice) * 10000 / openingPrice
            if (closingPrice < position.openingPrice) {
                pnl = int256((position.openingPrice - closingPrice) * 10000 / position.openingPrice);
            } else {
                pnl = -int256((closingPrice - position.openingPrice) * 10000 / position.openingPrice);
            }
        }

        // Set position to Closed state
        position.state = PositionState.Closed;

        // Emit event with PnL
        emit PositionClosed(gameId, player, pool, position.openingPrice, closingPrice, direction, pnl);

        return pnl;
    }

    function closePosition(uint256 gameId, Direction direction, uint256 nonce) public {
        Game storage game = games[gameId];

        bool isPlayer1 = msg.sender == game.player1;
        bool isPlayer2 = msg.sender == game.player2;
        if (!isPlayer1 && !isPlayer2) revert PlayerNotInGame();

        Position storage position;
        address pool;
        if (isPlayer1) {
            position = game.player1Position;
            pool = game.player1Pool;
        } else {
            position = game.player2Position;
            pool = game.player2Pool;
        }

        // Check that position has Open status
        if (position.state != PositionState.Open) revert PositionNotOpen();

        // Close the position and get PnL
        int256 pnl = _closePosition(gameId, direction, nonce, msg.sender, position, pool);

        // Store the PnL in the appropriate player's field
        if (isPlayer1) {
            game.player1Pnl += pnl;
        } else {
            game.player2Pnl += pnl;
        }
    }

    function finishGame(uint256 gameId, Direction direction, uint256 nonce) public {
        Game storage game = games[gameId];

        // Validate that game is in Started state
        if (game.state != GameState.Started) revert GameNotInStartedState();

        bool isPlayer1 = msg.sender == game.player1;
        bool isPlayer2 = msg.sender == game.player2;
        if (!isPlayer1 && !isPlayer2) revert PlayerNotInGame();

        // Validate that current timestamp is larger than gameEndTimestamp
        if (block.timestamp <= game.gameEndTimestamp) revert GameNotYetEnded();

        // If player has active position, close it
        Position storage playerPosition;
        address playerPool;
        if (isPlayer1) {
            playerPosition = game.player1Position;
            playerPool = game.player1Pool;
        } else {
            playerPosition = game.player2Position;
            playerPool = game.player2Pool;
        }

        // Close player's position if it's open
        if (playerPosition.state == PositionState.Open) {
            int256 pnl = _closePosition(gameId, direction, nonce, msg.sender, playerPosition, playerPool);

            // Update player's PnL
            if (isPlayer1) {
                game.player1Pnl += pnl;
            } else {
                game.player2Pnl += pnl;
            }
        }

        // Check if the other player has an open position
        Position storage otherPlayerPosition = isPlayer1 ? game.player2Position : game.player1Position;

        // If the other player doesn't have an open position, finish the game
        if (otherPlayerPosition.state == PositionState.Closed) {
            _finalizeGame(game, gameId);
        }
    }

    // Internal function to handle game finalization logic
    function _finalizeGame(Game storage game, uint256 gameId) internal {
        // Set game state to Finished
        game.state = GameState.Finished;

        // Clear player game statuses
        playerGameInfo[game.player1].inGame = false;
        playerGameInfo[game.player2].inGame = false;
        if (activeGames > 0) {
            activeGames -= 1;
        }

        // Determine the winner based on total PnL
        address winner;
        if (game.player1Pnl > game.player2Pnl) {
            // Player 1 wins
            winner = game.player1;
            uint256 fee = game.betAmount * feeBps * 2 / 10000;
            payable(game.player1).transfer(game.betAmount * 2 - fee);
            collectedFees += fee;
        } else if (game.player2Pnl > game.player1Pnl) {
            // Player 2 wins
            winner = game.player2;
            uint256 fee = game.betAmount * feeBps * 2 / 10000;
            payable(game.player2).transfer(game.betAmount * 2 - fee);
            collectedFees += fee;
        } else {
            // It's a tie, return bets to each player
            payable(game.player1).transfer(game.betAmount);
            payable(game.player2).transfer(game.betAmount);
        }

        // Emit GameFinished event
        emit GameFinished(gameId, winner, game.player1Pnl, game.player2Pnl);
    }

    function forceFinishGame(
        uint256 gameId,
        Direction player1Direction,
        uint256 player1Nonce,
        Direction player2Direction,
        uint256 player2Nonce
    ) public {
        Game storage game = games[gameId];

        // Validate that game is in Started state
        if (game.state != GameState.Started) revert GameNotInStartedState();

        // Validate that caller is backendAddress or current timestamp is larger than gameEndTimestamp
        bool isBackend = msg.sender == backendAddress;
        bool isGameEnded = block.timestamp > game.gameEndTimestamp;

        if (!isGameEnded) {
            revert GameNotYetEnded();
        }

        if (!isBackend) {
            // If not backend and game has not ended, revert
            revert NotBackendCaller();
        }

        // Close player1's position if it's open
        if (game.player1Position.state == PositionState.Open) {
            int256 pnl = _closePosition(
                gameId, player1Direction, player1Nonce, game.player1, game.player1Position, game.player1Pool
            );

            game.player1Pnl += pnl;
        }

        // Close player2's position if it's open
        if (game.player2Position.state == PositionState.Open) {
            int256 pnl = _closePosition(
                gameId, player2Direction, player2Nonce, game.player2, game.player2Position, game.player2Pool
            );

            game.player2Pnl += pnl;
        }

        _finalizeGame(game, gameId);
    }

    function withdrawFee() public onlyOwner {
        if (collectedFees == 0) {
            revert ZeroFeesToCollect();
        }

        uint256 toWithdraw = collectedFees;
        collectedFees = 0;
        (bool success,) = owner().call{value: toWithdraw}("");
        if (!success) {
            revert FeeTransferFailed();
        }

        emit FeesWithdrawn(toWithdraw);
    }
}
