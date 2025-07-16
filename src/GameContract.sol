// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.13;

import {Ownable} from "lib/openzeppelin-contracts/contracts/access/Ownable.sol";
import {ECDSA} from "lib/openzeppelin-contracts/contracts/utils/cryptography/ECDSA.sol";
import {MessageHashUtils} from "lib/openzeppelin-contracts/contracts/utils/cryptography/MessageHashUtils.sol";
import {EIP712} from "lib/openzeppelin-contracts/contracts/utils/cryptography/EIP712.sol";

error PreviousGameAlreadyCreated();
error PoolNotWhitelisted();
error GameNotInCreatedState();
error InvalidBetAmount();
error InvalidSignature();
error SignatureExpired();

contract GameContract is Ownable, EIP712 {
    event GameCreated(uint256 indexed gameId, address indexed player1, address pool, uint256 betAmount);
    event GameStarted(uint256 indexed gameId, address indexed player2, address pool);

    enum GameState {
        NotCreated,
        Created,
        Started,
        Finished
    }

    struct Game {
        uint256 betAmount;
        address player1;
        uint32 gameEndTimestamp;
        address player1Pool;
        address player2;
        address player2Pool;
        GameState state;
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
            state: GameState.Created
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

        // Validate game state is Created
        if (game.state != GameState.Created) revert GameNotInCreatedState();

        // Validate player 2 pool is whitelisted
        if (!isPoolWhitelisted(pool)) revert PoolNotWhitelisted();

        // Validate transaction amount equals game's bet amount
        if (msg.value != game.betAmount) revert InvalidBetAmount();

        // Validate current timestamp is less than expiration timestamp
        if (block.timestamp >= signatureExpiration) revert SignatureExpired();

        // Validate EIP-712 signature from player1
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

        // Update game state
        game.gameEndTimestamp = uint32(block.timestamp + 60);
        game.player2 = msg.sender;
        game.player2Pool = pool;
        game.state = GameState.Started;

        emit GameStarted(gameId, msg.sender, pool);
    }
}
