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

contract GameContract is Ownable, EIP712 {
    event GameCreated(uint256 indexed gameId, address indexed player1, address pool, uint256 betAmount);
    event GameStarted(uint256 indexed gameId, address indexed player2, address pool);
    event PositionPosted(uint256 indexed gameId, address indexed player, uint256 openingPrice, bytes32 hashedDirection);
    event PositionClosed(
        uint256 indexed gameId, address indexed player, uint256 closingPrice, Direction direction, int256 pnl
    );

    enum GameState {
        NotCreated,
        Created,
        Started,
        Finished
    }

    enum PositionState {
        Closed,
        Open
    }

    enum Direction {
        Long,
        Short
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

    mapping(uint256 => Game) private games;
    uint256 private currentGameId;

    mapping(address => bool) public poolAddressWhitelist;
    address public backendAddress;

    constructor(address initialBackendAddress) Ownable(msg.sender) EIP712("MortalCoin", "1") {
        backendAddress = initialBackendAddress;
    }

    function updateBackendAddress(address newBackendAddress) public onlyOwner {
        backendAddress = newBackendAddress;
    }

    function addPoolToWhitelist(address poolAddress) public onlyOwner {
        poolAddressWhitelist[poolAddress] = true;
    }

    function removePoolFromWhitelist(address poolAddress) public onlyOwner {
        poolAddressWhitelist[poolAddress] = false;
    }

    function isPoolWhitelisted(address poolAddress) public view returns (bool) {
        return poolAddressWhitelist[poolAddress];
    }

    function createGame(address pool) public payable returns (uint256) {
        uint256 currentId = currentGameId;
        if (games[currentId].state != GameState.NotCreated) revert PreviousGameAlreadyCreated();
        if (!isPoolWhitelisted(pool)) revert PoolNotWhitelisted();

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

        emit GameCreated(currentId, msg.sender, pool, msg.value);

        currentGameId++;

        return (currentId);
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

        emit GameStarted(gameId, msg.sender, pool);
    }

    function postPosition(uint256 gameId, bytes32 hashedDirection, bytes memory backendSignature) public {
        Game storage game = games[gameId];

        // Validate game state is Started
        if (game.state != GameState.Started) revert GameNotInStartedState();

        // Validate msg.sender is either player1 or player2
        bool isPlayer1 = msg.sender == game.player1;
        bool isPlayer2 = msg.sender == game.player2;
        if (!isPlayer1 && !isPlayer2) revert PlayerNotInGame();

        // Get the appropriate position and pool based on the player
        Position storage position;
        address pool;
        if (isPlayer1) {
            position = game.player1Position;
            pool = game.player1Pool;
        } else {
            position = game.player2Position;
            pool = game.player2Pool;
        }

        // Validate position state is Closed
        if (position.state != PositionState.Closed) revert PositionAlreadyOpen();

        // Validate EIP-712 signature for hashedDirection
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

        // Calculate price in the pool
        IUniswapV2Pair pairContract = IUniswapV2Pair(pool);
        (uint112 reserve0, uint112 reserve1,) = pairContract.getReserves();
        uint256 openingPrice = uint256(reserve0) * 1e18 / uint256(reserve1);

        // Create position for the player
        position.openingPrice = openingPrice;
        position.hashedDirection = hashedDirection;
        position.state = PositionState.Open;

        // Emit event
        emit PositionPosted(gameId, msg.sender, openingPrice, hashedDirection);
    }

    function closePosition(uint256 gameId, Direction direction, uint256 nonce) public {
        Game storage game = games[gameId];

        // Validate msg.sender is either player1 or player2
        bool isPlayer1 = msg.sender == game.player1;
        bool isPlayer2 = msg.sender == game.player2;
        if (!isPlayer1 && !isPlayer2) revert PlayerNotInGame();

        // Get the appropriate position and pool based on the player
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

        // Validate that keccak256 hash of gameId + direction + nonce is equal to hashedDirection
        bytes32 calculatedHash = keccak256(abi.encode(gameId, direction, nonce));
        if (calculatedHash != position.hashedDirection) revert InvalidHashedDirection();

        // Calculate current price in the pool
        IUniswapV2Pair pairContract = IUniswapV2Pair(pool);
        (uint112 reserve0, uint112 reserve1,) = pairContract.getReserves();
        uint256 closingPrice = uint256(reserve0) * 1e18 / uint256(reserve1);

        // Calculate PnL for a simulated $100 trade
        // token0 is expected to be a stable dollar coin
        int256 pnl;
        if (direction == Direction.Long) {
            // For Long positions, profit when price increases
            // Calculate: (closingPrice - openingPrice) / openingPrice * $100
            if (closingPrice > position.openingPrice) {
                pnl = int256((closingPrice - position.openingPrice) * 100 * 1e18 / position.openingPrice);
            } else {
                pnl = -int256((position.openingPrice - closingPrice) * 100 * 1e18 / position.openingPrice);
            }
        } else {
            // For Short positions, profit when price decreases
            // Calculate: (openingPrice - closingPrice) / openingPrice * $100
            if (closingPrice < position.openingPrice) {
                pnl = int256((position.openingPrice - closingPrice) * 100 * 1e18 / position.openingPrice);
            } else {
                pnl = -int256((closingPrice - position.openingPrice) * 100 * 1e18 / position.openingPrice);
            }
        }

        // Store the PnL in the appropriate player's field
        if (isPlayer1) {
            game.player1Pnl += pnl;
        } else {
            game.player2Pnl += pnl;
        }

        // Set position to Closed state
        position.state = PositionState.Closed;

        // Emit event with PnL
        emit PositionClosed(gameId, msg.sender, closingPrice, direction, pnl);
    }
}
