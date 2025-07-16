// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.13;

import {Ownable} from "lib/openzeppelin-contracts/contracts/access/Ownable.sol";

error PreviousGameAlreadyCreated();
error PoolNotWhitelisted();

contract GameContract is Ownable {
    event GameCreated(uint256 indexed gameId, address indexed player1, address pool, uint256 betAmount);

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
    uint256 private lastGameId;

    mapping(address => bool) public poolAddressWhitelist;
    address public backendAddress;

    constructor(address initialBackendAddress) Ownable(msg.sender) {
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

    function createGame(address pool) public payable {
        if (games[lastGameId].state != GameState.NotCreated) revert PreviousGameAlreadyCreated();
        if (!isPoolWhitelisted(pool)) revert PoolNotWhitelisted();

        games[lastGameId] = Game({
            betAmount: msg.value,
            player1: msg.sender,
            gameEndTimestamp: 0,
            player1Pool: pool,
            player2: address(0),
            player2Pool: address(0),
            state: GameState.Created
        });

        emit GameCreated(lastGameId, msg.sender, pool, msg.value);

        lastGameId++;
    }
}
