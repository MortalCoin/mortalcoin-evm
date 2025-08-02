// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.13;

import {Test, console} from "forge-std/Test.sol";
import {GameContract} from "../src/GameContract.sol";
import {ECDSA} from "lib/openzeppelin-contracts/contracts/utils/cryptography/ECDSA.sol";
import {MessageHashUtils} from "lib/openzeppelin-contracts/contracts/utils/cryptography/MessageHashUtils.sol";
import {TestERC20} from "./mocks/TestERC20.sol";
import {MockUniswapV2Factory} from "./mocks/MockUniswapV2Factory.sol";
import {MockUniswapV2Pair} from "./mocks/MockUniswapV2Pair.sol";
import {IUniswapV2Pair} from "./interfaces/IUniswapV2Pair.sol";

contract CancelGameTest is Test {
    GameContract public gameContract;
    address owner;
    address user;
    address poolAddress;
    address backendAddress;

    // Uniswap V2 related variables
    TestERC20 public token0;
    TestERC20 public token1;
    MockUniswapV2Factory public factory;
    IUniswapV2Pair public pair;

    function setUp() public {
        owner = makeAddr("owner");
        user = address(0x1);
        backendAddress = address(0x3);

        vm.startPrank(owner);
        gameContract = new GameContract(backendAddress);

        token0 = new TestERC20("Token0", "TKN0", 1_000_000 ether);
        token1 = new TestERC20("Token1", "TKN1", 1_000_000 ether);

        factory = new MockUniswapV2Factory(owner);
        poolAddress = factory.createPair(address(token0), address(token1));
        pair = IUniswapV2Pair(poolAddress);

        token0.transfer(poolAddress, 100_000 ether);
        token1.transfer(poolAddress, 100_000 ether);
        pair.mint(owner);
        vm.stopPrank();
    }

    // Helper function to create a game and return the game ID
    function _createGame(address player, address pool, uint256 betAmount) internal returns (uint256) {
        vm.deal(player, betAmount);
        vm.prank(player);
        return gameContract.createGame{value: betAmount}(pool);
    }

    // Helper function to generate a valid signature for joining a game
    function _generateJoinGameSignature(
        uint256 privateKey,
        uint256 gameId,
        address player2,
        uint256 signatureExpiration
    ) internal view returns (bytes memory) {
        // Create the EIP-712 signature
        bytes32 structHash = keccak256(
            abi.encode(
                keccak256("JoinGame(uint256 gameId,address player2,uint256 signatureExpiration)"),
                gameId,
                player2,
                signatureExpiration
            )
        );

        // Calculate the domain separator
        bytes32 domainSeparator = keccak256(
            abi.encode(
                keccak256("EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)"),
                keccak256("MortalCoin"),
                keccak256("1"),
                block.chainid,
                address(gameContract)
            )
        );

        // Calculate the digest
        bytes32 digest = MessageHashUtils.toTypedDataHash(domainSeparator, structHash);

        // Sign the digest
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(privateKey, digest);
        return abi.encodePacked(r, s, v);
    }

    // Test successful game cancellation by the creator
    function testCancelGameSuccess() public {
        // Setup: Add pool to whitelist
        vm.prank(owner);
        gameContract.addPoolToWhitelist(poolAddress, GameContract.StableToken.Token0);

        // Setup: Create a game as player1
        address player1 = address(0x1234);
        uint256 betAmount = 1 ether;
        uint256 gameId = _createGame(player1, poolAddress, betAmount);

        // Verify game is in Created state
        uint256 gameBetAmount;
        address gamePlayer1;
        GameContract.GameState gameState;
        (gameBetAmount, gamePlayer1,,,,, gameState,,,,) = gameContract.games(gameId);
        assertEq(uint256(gameState), uint256(GameContract.GameState.Created), "Game should be in Created state");
        assertEq(gamePlayer1, player1, "Game player1 should be set correctly");
        assertEq(gameBetAmount, betAmount, "Game bet amount should be set correctly");

        // Verify player1 is in a game
        bool inGame;
        uint256 playerGameId;
        GameContract.PlayerRole role;
        (inGame, playerGameId, role) = gameContract.playerGameInfo(player1);
        assertTrue(inGame, "Player1 should be marked as in game");
        assertEq(playerGameId, gameId, "Game ID should match for player1");
        assertEq(uint256(role), uint256(GameContract.PlayerRole.Creator), "Player1 role should be Creator");

        // Record player1's balance before cancellation
        uint256 player1BalanceBefore = player1.balance;

        // Expect GameCancelled event to be emitted with correct parameters
        vm.expectEmit(true, true, false, true);
        emit GameContract.GameCancelled(gameId, player1, betAmount);

        // Cancel the game as player1
        vm.prank(player1);
        gameContract.cancelGame(gameId);

        // Verify game is now in Cancelled state
        (,,,,,, gameState,,,,) = gameContract.games(gameId);
        assertEq(uint256(gameState), uint256(GameContract.GameState.Cancelled), "Game should be in Cancelled state");

        // Verify player1 is no longer in a game
        (inGame,,) = gameContract.playerGameInfo(player1);
        assertFalse(inGame, "Player1 should no longer be marked as in game");

        // Verify player1 received their bet amount back
        assertEq(
            player1.balance, player1BalanceBefore + betAmount, "Player1 should have received their bet amount back"
        );
    }

    // Test failure when trying to cancel a game that's not in Created state
    function testCancelGameFailureGameNotInCreatedState() public {
        // Setup: Add pools to whitelist
        vm.prank(owner);
        gameContract.addPoolToWhitelist(poolAddress, GameContract.StableToken.Token0);

        // Setup: Generate player1's private key and address
        uint256 player1PrivateKey = 1;
        address player1 = vm.addr(player1PrivateKey);
        address player2 = address(0x5678);

        // Setup: Create a game as player1
        uint256 betAmount = 1 ether;
        uint256 gameId = _createGame(player1, poolAddress, betAmount);

        // Setup: Player2 joins the game, changing its state to Started
        vm.deal(player2, betAmount);
        uint256 signatureExpiration = block.timestamp + 3600;
        bytes memory signature = _generateJoinGameSignature(player1PrivateKey, gameId, player2, signatureExpiration);

        vm.prank(player2);
        gameContract.joinGame{value: betAmount}(gameId, poolAddress, signatureExpiration, signature);

        // Verify game is in Started state
        GameContract.GameState gameState;
        (,,,,,, gameState,,,,) = gameContract.games(gameId);
        assertEq(uint256(gameState), uint256(GameContract.GameState.Started), "Game should be in Started state");

        // Expect revert when trying to cancel a game not in Created state
        vm.expectRevert(abi.encodeWithSignature("GameNotInCreatedState()"));
        vm.prank(player1);
        gameContract.cancelGame(gameId);
    }

    // Test failure when a non-creator tries to cancel the game
    function testCancelGameFailureNonCreator() public {
        // Setup: Add pool to whitelist
        vm.prank(owner);
        gameContract.addPoolToWhitelist(poolAddress, GameContract.StableToken.Token0);

        // Setup: Create a game as player1
        address player1 = address(0x1234);
        address nonCreator = address(0x5678);
        uint256 betAmount = 1 ether;
        uint256 gameId = _createGame(player1, poolAddress, betAmount);

        // Verify game is in Created state
        address gamePlayer1;
        GameContract.GameState gameState;
        (, gamePlayer1,,,,, gameState,,,,) = gameContract.games(gameId);
        assertEq(uint256(gameState), uint256(GameContract.GameState.Created), "Game should be in Created state");
        assertEq(gamePlayer1, player1, "Game player1 should be set correctly");

        // Expect revert when a non-creator tries to cancel the game
        vm.expectRevert(abi.encodeWithSignature("PlayerNotInGame()"));
        vm.prank(nonCreator);
        gameContract.cancelGame(gameId);
    }

    // Test cancellation of multiple games
    function testCancelMultipleGames() public {
        // Setup: Add pool to whitelist
        vm.prank(owner);
        gameContract.addPoolToWhitelist(poolAddress, GameContract.StableToken.Token0);

        // Setup: Create two games with different players
        address player1 = address(0x1234);
        address player2 = address(0x5678);
        uint256 betAmount = 1 ether;

        uint256 gameId1 = _createGame(player1, poolAddress, betAmount);
        uint256 gameId2 = _createGame(player2, poolAddress, betAmount);

        // Record players' balances before cancellation
        uint256 player1BalanceBefore = player1.balance;
        uint256 player2BalanceBefore = player2.balance;

        // Cancel the first game as player1
        vm.prank(player1);
        gameContract.cancelGame(gameId1);

        // Verify game1 is now in Cancelled state
        GameContract.GameState gameState1;
        (,,,,,, gameState1,,,,) = gameContract.games(gameId1);
        assertEq(uint256(gameState1), uint256(GameContract.GameState.Cancelled), "Game1 should be in Cancelled state");

        // Verify player1 is no longer in a game
        bool inGame1;
        (inGame1,,) = gameContract.playerGameInfo(player1);
        assertFalse(inGame1, "Player1 should no longer be marked as in game");

        // Verify player1 received their bet amount back
        assertEq(
            player1.balance, player1BalanceBefore + betAmount, "Player1 should have received their bet amount back"
        );

        // Cancel the second game as player2
        vm.prank(player2);
        gameContract.cancelGame(gameId2);

        // Verify game2 is now in Cancelled state
        GameContract.GameState gameState2;
        (,,,,,, gameState2,,,,) = gameContract.games(gameId2);
        assertEq(uint256(gameState2), uint256(GameContract.GameState.Cancelled), "Game2 should be in Cancelled state");

        // Verify player2 is no longer in a game
        bool inGame2;
        (inGame2,,) = gameContract.playerGameInfo(player2);
        assertFalse(inGame2, "Player2 should no longer be marked as in game");

        // Verify player2 received their bet amount back
        assertEq(
            player2.balance, player2BalanceBefore + betAmount, "Player2 should have received their bet amount back"
        );
    }

    // Test that a player can create a new game after cancelling a previous one
    function testCreateGameAfterCancellation() public {
        // Setup: Add pool to whitelist
        vm.prank(owner);
        gameContract.addPoolToWhitelist(poolAddress, GameContract.StableToken.Token0);

        // Setup: Create a game as player1
        address player1 = address(0x1234);
        uint256 betAmount = 1 ether;
        uint256 gameId1 = _createGame(player1, poolAddress, betAmount);

        // Cancel the game as player1
        vm.prank(player1);
        gameContract.cancelGame(gameId1);

        // Verify player1 is no longer in a game
        bool inGame;
        (inGame,,) = gameContract.playerGameInfo(player1);
        assertFalse(inGame, "Player1 should no longer be marked as in game");

        // Create a new game as player1
        vm.deal(player1, betAmount);
        vm.prank(player1);
        uint256 gameId2 = gameContract.createGame{value: betAmount}(poolAddress);

        // Verify the new game was created successfully
        address gamePlayer1;
        GameContract.GameState gameState;
        (, gamePlayer1,,,,, gameState,,,,) = gameContract.games(gameId2);
        assertEq(uint256(gameState), uint256(GameContract.GameState.Created), "New game should be in Created state");
        assertEq(gamePlayer1, player1, "New game player1 should be set correctly");

        // Verify player1 is now in the new game
        uint256 playerGameId;
        GameContract.PlayerRole role;
        (inGame, playerGameId, role) = gameContract.playerGameInfo(player1);
        assertTrue(inGame, "Player1 should be marked as in game");
        assertEq(playerGameId, gameId2, "Game ID should match for player1");
        assertEq(uint256(role), uint256(GameContract.PlayerRole.Creator), "Player1 role should be Creator");
    }
}
