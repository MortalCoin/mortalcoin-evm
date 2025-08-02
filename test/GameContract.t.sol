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

contract GameContractTest is Test {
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

    function testOwnerCanAddPoolToWhitelist() public {
        vm.prank(owner);
        gameContract.addPoolToWhitelist(poolAddress, GameContract.StableToken.Token0);
        assertTrue(gameContract.isPoolWhitelisted(poolAddress));
    }

    function testNonOwnerCannotAddPoolToWhitelist() public {
        vm.prank(user);
        vm.expectRevert(abi.encodeWithSignature("OwnableUnauthorizedAccount(address)", user));
        gameContract.addPoolToWhitelist(poolAddress, GameContract.StableToken.Token0);

        // Verify the pool is not whitelisted
        assertFalse(gameContract.isPoolWhitelisted(poolAddress));
    }

    function testCreateGameWithWhitelistedPool() public {
        vm.prank(owner);
        gameContract.addPoolToWhitelist(poolAddress, GameContract.StableToken.Token0);

        vm.deal(user, 1 ether);

        vm.prank(user);

        // Expect GameCreated event to be emitted with correct parameters
        vm.expectEmit(true, true, false, true);
        emit GameContract.GameCreated(0, user, poolAddress, 1 ether);

        gameContract.createGame{value: 1 ether}(poolAddress);

        // Verify playerGameInfo is properly set for the creator
        (bool inGame, uint256 gameId, GameContract.PlayerRole role) = gameContract.playerGameInfo(user);
        assertTrue(inGame, "Player should be marked as in game");
        assertEq(gameId, 0, "Game ID should be set to 0");
        assertEq(uint256(role), uint256(GameContract.PlayerRole.Creator), "Player role should be Creator");
    }

    function testCreateGameWithNonWhitelistedPool() public {
        vm.prank(user);
        vm.deal(user, 1 ether);
        vm.expectRevert(abi.encodeWithSignature("PoolNotWhitelisted()"));

        gameContract.createGame{value: 1 ether}(poolAddress);
    }

    function testCreateGameAfterPreviousGame() public {
        vm.prank(owner);
        gameContract.addPoolToWhitelist(poolAddress, GameContract.StableToken.Token0);

        // Create first game with user1
        address user1 = address(0x20);
        vm.deal(user1, 1 ether);
        vm.prank(user1);
        uint256 gameId1 = gameContract.createGame{value: 1 ether}(poolAddress);

        // Create second game with user2 (different user)
        address user2 = address(0x21);
        vm.deal(user2, 1 ether);
        vm.prank(user2);
        uint256 gameId2 = gameContract.createGame{value: 1 ether}(poolAddress);

        // Verify both games were created with different IDs
        assertEq(gameId2, gameId1 + 1, "Second game ID should be one more than first game ID");

        // Verify both users are marked as in their respective games
        (bool user1InGame, uint256 user1GameId, GameContract.PlayerRole user1Role) = gameContract.playerGameInfo(user1);
        (bool user2InGame, uint256 user2GameId, GameContract.PlayerRole user2Role) = gameContract.playerGameInfo(user2);

        assertTrue(user1InGame, "User1 should be marked as in game");
        assertTrue(user2InGame, "User2 should be marked as in game");
        assertEq(user1GameId, gameId1, "User1 should be in game1");
        assertEq(user2GameId, gameId2, "User2 should be in game2");
        assertEq(uint256(user1Role), uint256(GameContract.PlayerRole.Creator), "User1 role should be Creator");
        assertEq(uint256(user2Role), uint256(GameContract.PlayerRole.Creator), "User2 role should be Creator");
    }

    // Test failure when player tries to create a game while already in a game
    function testCreateGameFailurePlayerAlreadyInGame() public {
        vm.prank(owner);
        gameContract.addPoolToWhitelist(poolAddress, GameContract.StableToken.Token0);

        // Setup: Create two players
        address player1 = address(0x1234);
        address player2 = address(0x5678);

        // Player1 creates a game
        vm.deal(player1, 2 ether);
        vm.prank(player1);
        uint256 gameId = gameContract.createGame{value: 1 ether}(poolAddress);

        // Verify player1 is in a game
        (bool inGame, uint256 player1GameId, GameContract.PlayerRole role) = gameContract.playerGameInfo(player1);
        assertTrue(inGame, "Player1 should be marked as in game");
        assertEq(player1GameId, gameId, "Game ID should match for player1");
        assertEq(uint256(role), uint256(GameContract.PlayerRole.Creator), "Player1 role should be Creator");

        // Player1 tries to create another game while already in a game
        uint256 currentGameIdBefore = gameContract.currentGameId();

        // This should fail with PlayerAlreadyInGame
        vm.deal(player1, 1 ether); // Ensure player1 has enough ETH
        vm.prank(player1);
        (bool success,) =
            address(gameContract).call{value: 1 ether}(abi.encodeWithSignature("createGame(address)", poolAddress));

        assertFalse(success, "Creating a second game should fail");

        // Verify player1's game info hasn't changed
        (inGame, player1GameId, role) = gameContract.playerGameInfo(player1);
        assertTrue(inGame, "Player1 should still be marked as in game");
        assertEq(player1GameId, gameId, "Game ID should still match for player1");
        assertEq(uint256(role), uint256(GameContract.PlayerRole.Creator), "Player1 role should still be Creator");

        // Verify currentGameId hasn't changed
        assertEq(gameContract.currentGameId(), currentGameIdBefore, "currentGameId should not have increased");

        // Setup: Player2 joins the game
        // First, create a private key for player1 to sign the join message
        uint256 player1PrivateKey = 1234;
        address player1WithKey = vm.addr(player1PrivateKey);

        // Create a new game with player1WithKey
        vm.deal(player1WithKey, 1 ether);
        vm.prank(player1WithKey);
        uint256 gameId2 = gameContract.createGame{value: 1 ether}(poolAddress);

        // Player2 joins the game
        vm.deal(player2, 1 ether);
        uint256 signatureExpiration = block.timestamp + 3600;
        bytes memory signature = _generateJoinGameSignature(player1PrivateKey, gameId2, player2, signatureExpiration);

        vm.prank(player2);
        gameContract.joinGame{value: 1 ether}(gameId2, poolAddress, signatureExpiration, signature);

        // Verify player2 is in a game
        uint256 player2GameId;
        GameContract.PlayerRole player2Role;
        (inGame, player2GameId, player2Role) = gameContract.playerGameInfo(player2);
        assertTrue(inGame, "Player2 should be marked as in game");
        assertEq(player2GameId, gameId2, "Game ID should match for player2");
        assertEq(
            uint256(player2Role), uint256(GameContract.PlayerRole.Participant), "Player2 role should be Participant"
        );

        // Player2 tries to create a game while already in a game
        currentGameIdBefore = gameContract.currentGameId();

        // This should fail with PlayerAlreadyInGame
        vm.deal(player2, 1 ether); // Ensure player2 has enough ETH
        vm.prank(player2);
        (success,) =
            address(gameContract).call{value: 1 ether}(abi.encodeWithSignature("createGame(address)", poolAddress));

        assertFalse(success, "Creating a game while already in a game should fail");

        // Verify player2's game info hasn't changed
        (inGame, player2GameId, player2Role) = gameContract.playerGameInfo(player2);
        assertTrue(inGame, "Player2 should still be marked as in game");
        assertEq(player2GameId, gameId2, "Game ID should still match for player2");
        assertEq(
            uint256(player2Role),
            uint256(GameContract.PlayerRole.Participant),
            "Player2 role should still be Participant"
        );

        // Verify currentGameId hasn't changed
        assertEq(gameContract.currentGameId(), currentGameIdBefore, "currentGameId should not have increased");
    }

    function testBackendAddressInitialization() public {
        // Verify that the backend address is initialized correctly in the constructor
        assertEq(gameContract.backendAddress(), backendAddress);
    }

    function testOwnerCanUpdateBackendAddress() public {
        address newBackendAddress = address(0x4);

        vm.prank(owner);
        gameContract.updateBackendAddress(newBackendAddress);

        assertEq(gameContract.backendAddress(), newBackendAddress);
    }

    function testNonOwnerCannotUpdateBackendAddress() public {
        address newBackendAddress = address(0x4);

        // Non-owner should not be able to update the backend address
        vm.prank(user);
        vm.expectRevert(abi.encodeWithSignature("OwnableUnauthorizedAccount(address)", user));
        gameContract.updateBackendAddress(newBackendAddress);

        // Verify the backend address was not updated
        assertEq(gameContract.backendAddress(), backendAddress);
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

    // Test successful joining of a game
    function testJoinGameSuccess() public {
        // Setup: Add pools to whitelist
        address player1Pool = address(0x2);
        address player2Pool = address(0x3);
        vm.startPrank(owner);
        gameContract.addPoolToWhitelist(player1Pool, GameContract.StableToken.Token0);
        gameContract.addPoolToWhitelist(player2Pool, GameContract.StableToken.Token0);
        vm.stopPrank();

        // Setup: Generate player1's private key and address
        uint256 player1PrivateKey = 1;
        address player1 = vm.addr(player1PrivateKey);

        // Setup: Create a game as player1
        uint256 betAmount = 1 ether;
        uint256 gameId = _createGame(player1, player1Pool, betAmount);

        // Verify playerGameInfo is properly set for player1 (creator)
        (bool player1InGame, uint256 player1GameId, GameContract.PlayerRole player1Role) =
            gameContract.playerGameInfo(player1);
        assertTrue(player1InGame, "Player1 should be marked as in game");
        assertEq(player1GameId, gameId, "Game ID should match for player1");
        assertEq(uint256(player1Role), uint256(GameContract.PlayerRole.Creator), "Player1 role should be Creator");

        // Setup: Prepare player2 to join the game
        address player2 = address(0x5);
        vm.deal(player2, betAmount);

        // Create a valid signature from player1
        uint256 signatureExpiration = block.timestamp + 3600; // 1 hour from now
        bytes memory signature = _generateJoinGameSignature(player1PrivateKey, gameId, player2, signatureExpiration);

        // Expect GameStarted event to be emitted with correct parameters
        vm.expectEmit(true, true, false, true);
        emit GameContract.GameStarted(gameId, player2, player2Pool);

        // Join the game as player2
        vm.prank(player2);
        gameContract.joinGame{value: betAmount}(gameId, player2Pool, signatureExpiration, signature);

        // Verify playerGameInfo is properly set for player2 (participant)
        (bool player2InGame, uint256 player2GameId, GameContract.PlayerRole player2Role) =
            gameContract.playerGameInfo(player2);
        assertTrue(player2InGame, "Player2 should be marked as in game");
        assertEq(player2GameId, gameId, "Game ID should match for player2");
        assertEq(
            uint256(player2Role), uint256(GameContract.PlayerRole.Participant), "Player2 role should be Participant"
        );
        assertEq(gameContract.activeGames(), 1, "activeGames should increase");
    }

    // Test failure when game is not in Created state
    function testJoinGameFailureGameNotInCreatedState() public {
        // Setup: Add pools to whitelist
        address player1Pool = address(0x2);
        address player2Pool = address(0x3);

        vm.startPrank(owner);
        gameContract.addPoolToWhitelist(player1Pool, GameContract.StableToken.Token0);
        gameContract.addPoolToWhitelist(player2Pool, GameContract.StableToken.Token0);
        vm.stopPrank();

        // Setup: Generate player1's private key and address
        uint256 player1PrivateKey = 1;
        address player1 = vm.addr(player1PrivateKey);

        // Setup: Create a game as player1
        uint256 betAmount = 1 ether;
        uint256 gameId = _createGame(player1, player1Pool, betAmount);

        // Setup: Player2 joins the game first
        address player2 = address(0x5);
        vm.deal(player2, betAmount);
        uint256 signatureExpiration = block.timestamp + 3600;
        bytes memory signature = _generateJoinGameSignature(player1PrivateKey, gameId, player2, signatureExpiration);

        vm.prank(player2);
        gameContract.joinGame{value: betAmount}(gameId, player2Pool, signatureExpiration, signature);

        // Test: Another player tries to join the same game
        address player3 = address(0x6);
        vm.deal(player3, betAmount);

        vm.expectRevert(abi.encodeWithSignature("GameNotInCreatedState()"));
        vm.prank(player3);
        gameContract.joinGame{value: betAmount}(gameId, player2Pool, signatureExpiration, signature);
    }

    // Test failure when pool is not whitelisted
    function testJoinGameFailurePoolNotWhitelisted() public {
        // Setup: Add pool to whitelist
        address player1Pool = address(0x2);

        vm.prank(owner);
        gameContract.addPoolToWhitelist(player1Pool, GameContract.StableToken.Token0);

        // Setup: Generate player1's private key and address
        uint256 player1PrivateKey = 1;
        address player1 = vm.addr(player1PrivateKey);

        // Setup: Create a game as player1
        uint256 betAmount = 1 ether;
        uint256 gameId = _createGame(player1, player1Pool, betAmount);

        // Setup: Prepare player2 to join the game
        address player2 = address(0x5);
        vm.deal(player2, betAmount);

        // Create a valid signature from player1
        uint256 signatureExpiration = block.timestamp + 3600;
        bytes memory signature = _generateJoinGameSignature(player1PrivateKey, gameId, player2, signatureExpiration);

        // Test: Player2 tries to join with a non-whitelisted pool
        address nonWhitelistedPool = address(0x7);

        vm.expectRevert(abi.encodeWithSignature("PoolNotWhitelisted()"));
        vm.prank(player2);
        gameContract.joinGame{value: betAmount}(gameId, nonWhitelistedPool, signatureExpiration, signature);
    }

    // Test failure when bet amount is incorrect
    function testJoinGameFailureInvalidBetAmount() public {
        // Setup: Add pools to whitelist
        address player1Pool = address(0x2);
        address player2Pool = address(0x3);

        vm.startPrank(owner);
        gameContract.addPoolToWhitelist(player1Pool, GameContract.StableToken.Token0);
        gameContract.addPoolToWhitelist(player2Pool, GameContract.StableToken.Token0);
        vm.stopPrank();

        // Setup: Generate player1's private key and address
        uint256 player1PrivateKey = 1;
        address player1 = vm.addr(player1PrivateKey);

        // Setup: Create a game as player1
        uint256 betAmount = 1 ether;
        uint256 gameId = _createGame(player1, player1Pool, betAmount);

        // Setup: Prepare player2 to join the game
        address player2 = address(0x5);
        vm.deal(player2, 0.5 ether);

        // Create a valid signature from player1
        uint256 signatureExpiration = block.timestamp + 3600;
        bytes memory signature = _generateJoinGameSignature(player1PrivateKey, gameId, player2, signatureExpiration);

        // Test: Player2 tries to join with incorrect bet amount
        vm.expectRevert(abi.encodeWithSignature("InvalidBetAmount()"));
        vm.prank(player2);
        gameContract.joinGame{value: 0.5 ether}(gameId, player2Pool, signatureExpiration, signature);
    }

    // Test failure when signature is expired
    function testJoinGameFailureSignatureExpired() public {
        // Setup: Add pools to whitelist
        address player1Pool = address(0x2);
        address player2Pool = address(0x3);

        vm.startPrank(owner);
        gameContract.addPoolToWhitelist(player1Pool, GameContract.StableToken.Token0);
        gameContract.addPoolToWhitelist(player2Pool, GameContract.StableToken.Token0);
        vm.stopPrank();

        // Setup: Generate player1's private key and address
        uint256 player1PrivateKey = 1;
        address player1 = vm.addr(player1PrivateKey);

        // Setup: Create a game as player1
        uint256 betAmount = 1 ether;
        uint256 gameId = _createGame(player1, player1Pool, betAmount);

        // Setup: Prepare player2 to join the game
        address player2 = address(0x5);
        vm.deal(player2, betAmount);

        // Create an expired signature
        uint256 expiredTimestamp = block.timestamp - 1;
        bytes memory signature = _generateJoinGameSignature(player1PrivateKey, gameId, player2, expiredTimestamp);

        // Test: Player2 tries to join with expired signature
        vm.expectRevert(abi.encodeWithSignature("SignatureExpired()"));
        vm.prank(player2);
        gameContract.joinGame{value: betAmount}(gameId, player2Pool, expiredTimestamp, signature);
    }

    // Test failure when signature is invalid
    function testJoinGameFailureInvalidSignature() public {
        // Setup: Add pools to whitelist
        address player1Pool = address(0x2);
        address player2Pool = address(0x3);

        vm.startPrank(owner);
        gameContract.addPoolToWhitelist(player1Pool, GameContract.StableToken.Token0);
        gameContract.addPoolToWhitelist(player2Pool, GameContract.StableToken.Token0);
        vm.stopPrank();

        // Setup: Generate player1's private key and address
        uint256 player1PrivateKey = 1;
        address player1 = vm.addr(player1PrivateKey);

        // Setup: Create a game as player1
        uint256 betAmount = 1 ether;
        uint256 gameId = _createGame(player1, player1Pool, betAmount);

        // Setup: Prepare player2 to join the game
        address player2 = address(0x5);
        vm.deal(player2, betAmount);

        // Create a signature with a different private key
        uint256 differentPrivateKey = 2;
        uint256 signatureExpiration = block.timestamp + 3600;
        bytes memory invalidSignature =
            _generateJoinGameSignature(differentPrivateKey, gameId, player2, signatureExpiration);

        // Test: Player2 tries to join with invalid signature
        vm.expectRevert(abi.encodeWithSignature("InvalidSignature()"));
        vm.prank(player2);
        gameContract.joinGame{value: betAmount}(gameId, player2Pool, signatureExpiration, invalidSignature);
    }

    // Test that a player cannot join a game when already in a game
    function testPlayerCannotJoinGameWhenAlreadyInGame() public {
        // Setup: Add pool to whitelist
        vm.prank(owner);
        gameContract.addPoolToWhitelist(poolAddress, GameContract.StableToken.Token0);

        // Generate private keys for the creators and link them to addresses
        uint256 creator1PrivateKey = 100;
        uint256 creator2PrivateKey = 101;
        address creator1 = vm.addr(creator1PrivateKey); // Generate address from private key
        address creator2 = vm.addr(creator2PrivateKey); // Generate address from private key

        // Creator1 creates game1
        vm.deal(creator1, 1 ether);
        vm.prank(creator1);
        uint256 gameId1 = gameContract.createGame{value: 1 ether}(poolAddress);

        // Creator2 creates game2
        vm.deal(creator2, 1 ether);
        vm.prank(creator2);
        uint256 gameId2 = gameContract.createGame{value: 1 ether}(poolAddress);

        // Setup: Create a player who will try to join both games
        address player = address(0x102);
        vm.deal(player, 2 ether);

        // Player joins game1
        uint256 signatureExpiration = block.timestamp + 3600;
        bytes memory signature1 = _generateJoinGameSignature(creator1PrivateKey, gameId1, player, signatureExpiration);

        vm.prank(player);
        gameContract.joinGame{value: 1 ether}(gameId1, poolAddress, signatureExpiration, signature1);

        // Verify player is now in game1
        (bool inGame, uint256 playerGameId, GameContract.PlayerRole playerRole) = gameContract.playerGameInfo(player);
        assertTrue(inGame, "Player should be marked as in game");
        assertEq(playerGameId, gameId1, "Player should be in game1");
        assertEq(uint256(playerRole), uint256(GameContract.PlayerRole.Participant), "Player role should be Participant");

        // Player tries to join game2 while already in game1
        bytes memory signature2 = _generateJoinGameSignature(creator2PrivateKey, gameId2, player, signatureExpiration);

        vm.expectRevert(abi.encodeWithSignature("PlayerAlreadyInGame()"));
        vm.prank(player);
        gameContract.joinGame{value: 1 ether}(gameId2, poolAddress, signatureExpiration, signature2);

        // Verify player is still in game1 and not in game2
        (inGame, playerGameId, playerRole) = gameContract.playerGameInfo(player);
        assertTrue(inGame, "Player should still be marked as in game");
        assertEq(playerGameId, gameId1, "Player should still be in game1");
        assertEq(
            uint256(playerRole), uint256(GameContract.PlayerRole.Participant), "Player role should still be Participant"
        );
    }

    // Helper function to generate a valid signature for posting a position
    function _generatePostPositionSignature(
        uint256 backendPrivateKey,
        uint256 gameId,
        address player,
        bytes32 hashedDirection
    ) internal view returns (bytes memory) {
        // Create the EIP-712 signature
        bytes32 structHash = keccak256(
            abi.encode(
                keccak256("PostPosition(uint256 gameId,address player,bytes32 hashedDirection)"),
                gameId,
                player,
                hashedDirection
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
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(backendPrivateKey, digest);
        return abi.encodePacked(r, s, v);
    }

    // Helper function to set up a game in Started state
    function _setupStartedGame(address player1, address player2) internal returns (uint256) {
        // Add pools to whitelist
        vm.prank(owner);
        gameContract.addPoolToWhitelist(poolAddress, GameContract.StableToken.Token0);

        // Generate player1's private key
        uint256 player1PrivateKey = 1;
        vm.deal(player1, 1 ether);

        // Create a game as player1
        vm.prank(player1);
        uint256 gameId = gameContract.createGame{value: 1 ether}(poolAddress);

        // Player2 joins the game
        vm.deal(player2, 1 ether);
        uint256 signatureExpiration = block.timestamp + 3600;
        bytes memory joinSignature = _generateJoinGameSignature(player1PrivateKey, gameId, player2, signatureExpiration);

        vm.prank(player2);
        gameContract.joinGame{value: 1 ether}(gameId, poolAddress, signatureExpiration, joinSignature);

        return gameId;
    }

    // Test successful position posting for player1
    function testPostPositionSuccessPlayer1() public {
        address player1 = vm.addr(1);
        address player2 = vm.addr(2);

        // Setup: Create a game and have player2 join
        uint256 gameId = _setupStartedGame(player1, player2);

        // Setup: Generate backend private key and address
        uint256 backendPrivateKey = 3;
        address backendAddr = vm.addr(backendPrivateKey);

        vm.prank(owner);
        gameContract.updateBackendAddress(backendAddr);

        // Create a hashed direction (in a real scenario, this would be a hash of "UP" or "DOWN")
        bytes32 hashedDirection = keccak256(abi.encodePacked("UP"));

        // Generate a valid signature from the backend
        bytes memory signature = _generatePostPositionSignature(backendPrivateKey, gameId, player1, hashedDirection);

        // Expect PositionPosted event to be emitted
        vm.expectEmit(true, true, true, true);
        // Calculate expected price based on current reserves
        (uint112 reserve0, uint112 reserve1,) = pair.getReserves();
        uint256 expectedPrice = uint256(reserve0) * 1e18 / uint256(reserve1);
        emit GameContract.PositionPosted(gameId, player1, poolAddress, expectedPrice, hashedDirection);

        // Post position as player1
        vm.prank(player1);
        gameContract.postPosition(gameId, hashedDirection, signature);
    }

    // Test successful position posting for player2
    function testPostPositionSuccessPlayer2() public {
        address player1 = vm.addr(1);
        address player2 = vm.addr(2);

        // Setup: Create a game and have player2 join
        uint256 gameId = _setupStartedGame(player1, player2);

        // Setup: Generate backend private key and address
        uint256 backendPrivateKey = 3;
        address backendAddr = vm.addr(backendPrivateKey);
        vm.prank(owner);
        gameContract.updateBackendAddress(backendAddr);

        // Create a hashed direction (in a real scenario, this would be a hash of "DOWN")
        bytes32 hashedDirection = keccak256(abi.encodePacked("DOWN"));

        // Generate a valid signature from the backend
        bytes memory signature = _generatePostPositionSignature(backendPrivateKey, gameId, player2, hashedDirection);

        // Expect PositionPosted event to be emitted
        vm.expectEmit(true, true, true, true);
        // Calculate expected price based on current reserves
        (uint112 reserve0, uint112 reserve1,) = pair.getReserves();
        uint256 expectedPrice = uint256(reserve0) * 1e18 / uint256(reserve1);
        emit GameContract.PositionPosted(gameId, player2, poolAddress, expectedPrice, hashedDirection);

        // Post position as player2
        vm.prank(player2);
        gameContract.postPosition(gameId, hashedDirection, signature);
    }

    // Test failure when game is not in Started state
    function testPostPositionFailureGameNotInStartedState() public {
        // Setup: Add pool to whitelist
        vm.prank(owner);
        gameContract.addPoolToWhitelist(poolAddress, GameContract.StableToken.Token0);

        address player1 = vm.addr(1);
        address player2 = vm.addr(2);

        // Setup: Create a game but don't start it
        vm.deal(player1, 1 ether);
        vm.prank(player1);
        uint256 gameId = gameContract.createGame{value: 1 ether}(poolAddress);

        // Setup: Generate backend private key and address
        uint256 backendPrivateKey = 3;
        address backendAddr = vm.addr(backendPrivateKey);
        vm.prank(owner);
        gameContract.updateBackendAddress(backendAddr);

        // Create a hashed direction
        bytes32 hashedDirection = keccak256(abi.encodePacked("UP"));

        // Generate a valid signature from the backend
        bytes memory signature = _generatePostPositionSignature(backendPrivateKey, gameId, player1, hashedDirection);

        // Expect revert when trying to post position for a game not in Started state
        vm.expectRevert(abi.encodeWithSignature("GameNotInStartedState()"));
        vm.prank(player1);
        gameContract.postPosition(gameId, hashedDirection, signature);
    }

    // Test failure when player is not in the game
    function testPostPositionFailurePlayerNotInGame() public {
        address player1 = vm.addr(1);
        address player2 = vm.addr(2);
        address nonPlayer = vm.addr(4);

        // Setup: Create a game and have player2 join
        uint256 gameId = _setupStartedGame(player1, player2);

        // Setup: Generate backend private key and address
        uint256 backendPrivateKey = 3;
        address backendAddr = vm.addr(backendPrivateKey);
        vm.prank(owner);
        gameContract.updateBackendAddress(backendAddr);

        // Create a hashed direction
        bytes32 hashedDirection = keccak256(abi.encodePacked("UP"));

        // Generate a valid signature from the backend
        bytes memory signature = _generatePostPositionSignature(backendPrivateKey, gameId, nonPlayer, hashedDirection);

        // Expect revert when a non-player tries to post a position
        vm.expectRevert(abi.encodeWithSignature("PlayerNotInGame()"));
        vm.prank(nonPlayer);
        gameContract.postPosition(gameId, hashedDirection, signature);
    }

    // Test failure when position is already open
    function testPostPositionFailurePositionAlreadyOpen() public {
        address player1 = vm.addr(1);
        address player2 = vm.addr(2);

        // Setup: Create a game and have player2 join
        uint256 gameId = _setupStartedGame(player1, player2);

        // Setup: Generate backend private key and address
        uint256 backendPrivateKey = 3;
        address backendAddr = vm.addr(backendPrivateKey);
        vm.prank(owner);
        gameContract.updateBackendAddress(backendAddr);

        // Create a hashed direction
        bytes32 hashedDirection = keccak256(abi.encodePacked("UP"));

        // Generate a valid signature from the backend
        bytes memory signature = _generatePostPositionSignature(backendPrivateKey, gameId, player1, hashedDirection);

        // Post position as player1
        vm.prank(player1);
        gameContract.postPosition(gameId, hashedDirection, signature);

        // Try to post position again
        vm.expectRevert(abi.encodeWithSignature("PositionAlreadyOpen()"));
        vm.prank(player1);
        gameContract.postPosition(gameId, hashedDirection, signature);
    }

    // Test failure when signature is invalid
    function testPostPositionFailureInvalidSignature() public {
        address player1 = vm.addr(1);
        address player2 = vm.addr(2);

        // Setup: Create a game and have player2 join
        uint256 gameId = _setupStartedGame(player1, player2);

        // Setup: Generate backend private key and address
        uint256 backendPrivateKey = 3;
        address backendAddr = vm.addr(backendPrivateKey);
        vm.prank(owner);
        gameContract.updateBackendAddress(backendAddr);

        // Create a hashed direction
        bytes32 hashedDirection = keccak256(abi.encodePacked("UP"));

        // Generate an invalid signature using a different private key
        uint256 wrongPrivateKey = 5;
        bytes memory invalidSignature =
            _generatePostPositionSignature(wrongPrivateKey, gameId, player1, hashedDirection);

        // Expect revert when using an invalid signature
        vm.expectRevert(abi.encodeWithSignature("InvalidSignature()"));
        vm.prank(player1);
        gameContract.postPosition(gameId, hashedDirection, invalidSignature);
    }

    // Test failure when game has ended (current timestamp >= gameEndTimestamp)
    function testPostPositionFailureGameEnded() public {
        address player1 = vm.addr(1);
        address player2 = vm.addr(2);

        // Setup: Create a game and have player2 join
        uint256 gameId = _setupStartedGame(player1, player2);

        // Setup: Generate backend private key and address
        uint256 backendPrivateKey = 3;
        address backendAddr = vm.addr(backendPrivateKey);
        vm.prank(owner);
        gameContract.updateBackendAddress(backendAddr);

        // Create a hashed direction
        bytes32 hashedDirection = keccak256(abi.encodePacked("UP"));

        // Generate a valid signature from the backend
        bytes memory signature = _generatePostPositionSignature(backendPrivateKey, gameId, player1, hashedDirection);

        // Warp time forward past the game end time (gameEndTimestamp is set to block.timestamp + 60 in joinGame)
        vm.warp(block.timestamp + 61);

        // Expect revert when trying to post position after game has ended
        vm.expectRevert(abi.encodeWithSignature("GameAlreadyEnded()"));
        vm.prank(player1);
        gameContract.postPosition(gameId, hashedDirection, signature);
    }

    function testUniswapV2PairSwap() public {
        // This test performs a swap on the UniswapV2Pair created in setUp()

        // Create a user who will perform the swap
        address swapper = address(0x7);

        // Transfer some token0 to the swapper
        uint256 swapAmount = 1000 ether;
        vm.prank(owner);

        uint256 swapperInitialToken1Balance = token1.balanceOf(swapper);

        // Get initial reserves
        (uint112 reserve0Before, uint112 reserve1Before,) = pair.getReserves();

        uint256 expectedOutputAmount = 1000 ether;

        vm.prank(owner);
        token0.transfer(address(pair), swapAmount);

        vm.stopPrank();

        pair.swap(0, expectedOutputAmount, swapper, "");

        // Verify balances after swap
        uint256 swapperFinalToken1Balance = token1.balanceOf(swapper);

        // Verify reserves were updated correctly
        (uint112 reserve0After, uint112 reserve1After,) = pair.getReserves();
        assertEq(reserve0After, reserve0Before + uint112(swapAmount), "Reserve0 should increase by swap amount");
        assertEq(
            reserve1After, reserve1Before - uint112(expectedOutputAmount), "Reserve1 should decrease by output amount"
        );

        // Check that token1 balance increased by expectedOutputAmount
        assertEq(
            swapperFinalToken1Balance,
            swapperInitialToken1Balance + expectedOutputAmount,
            "Token1 balance should increase by expected output amount"
        );
    }

    // Helper function to generate a hashed direction for position
    function _generateHashedDirection(uint256 gameId, GameContract.Direction direction, uint256 nonce)
        internal
        pure
        returns (bytes32)
    {
        return keccak256(abi.encode(gameId, direction, nonce));
    }

    // Helper function to set up a game with open positions
    function _setupGameWithOpenPositions(address player1, address player2)
        internal
        returns (uint256 gameId, uint256 nonce1, uint256 nonce2)
    {
        // Set up a game in Started state
        gameId = _setupStartedGame(player1, player2);

        // Generate backend private key and address
        uint256 backendPrivateKey = 3;
        address backendAddr = vm.addr(backendPrivateKey);
        vm.prank(owner);
        gameContract.updateBackendAddress(backendAddr);

        // Create nonces for the players
        nonce1 = 12345;
        nonce2 = 67890;

        // Create hashed directions for both players
        bytes32 player1HashedDirection = _generateHashedDirection(gameId, GameContract.Direction.Long, nonce1);
        bytes32 player2HashedDirection = _generateHashedDirection(gameId, GameContract.Direction.Short, nonce2);

        // Generate valid signatures from the backend
        bytes memory signature1 =
            _generatePostPositionSignature(backendPrivateKey, gameId, player1, player1HashedDirection);
        bytes memory signature2 =
            _generatePostPositionSignature(backendPrivateKey, gameId, player2, player2HashedDirection);

        // Post positions for both players
        vm.prank(player1);
        gameContract.postPosition(gameId, player1HashedDirection, signature1);

        vm.prank(player2);
        gameContract.postPosition(gameId, player2HashedDirection, signature2);

        return (gameId, nonce1, nonce2);
    }

    // Test successful position closing for player1
    function testClosePositionSuccessPlayer1() public {
        address player1 = vm.addr(1);
        address player2 = vm.addr(2);

        (uint256 gameId, uint256 nonce,) = _setupGameWithOpenPositions(player1, player2);

        // Record opening price
        (uint112 openingReserve0, uint112 openingReserve1,) = pair.getReserves();
        uint256 openingPrice = uint256(openingReserve0) * 1e18 / uint256(openingReserve1);

        address swapper = address(0x7);

        // For Long position, we want to increase the price (token0/token1)
        // To increase the price, we need to increase reserve0 and decrease reserve1
        // So we swap token0 for token1
        uint256 swapAmount = 10000 ether;
        vm.prank(owner);
        token0.transfer(swapper, swapAmount);

        // Calculate expected output amount based on reserves
        uint256 expectedOutputAmount = (uint256(openingReserve1) * swapAmount) / (uint256(openingReserve0) + swapAmount);

        vm.startPrank(swapper);
        token0.approve(address(pair), swapAmount);
        token0.transfer(address(pair), swapAmount);
        pair.swap(0, expectedOutputAmount, swapper, "");
        vm.stopPrank();

        // Calculate closing price after the swap
        (uint112 closingReserve0, uint112 closingReserve1,) = pair.getReserves();
        uint256 closingPrice = uint256(closingReserve0) * 1e18 / uint256(closingReserve1);

        // Calculate expected PnL for a Long position (profit when price increases)
        int256 expectedPnl = int256((closingPrice - openingPrice) * 10000 / openingPrice);

        // Expect PositionClosed event to be emitted with the correct PnL
        vm.expectEmit(true, true, true, true);
        emit GameContract.PositionClosed(
            gameId, player1, poolAddress, openingPrice, closingPrice, GameContract.Direction.Long, expectedPnl
        );

        // Close position as player1
        vm.prank(player1);
        gameContract.closePosition(gameId, GameContract.Direction.Long, nonce);
    }

    // Test successful position closing for player2
    function testClosePositionSuccessPlayer2() public {
        address player1 = vm.addr(1);
        address player2 = vm.addr(2);

        (uint256 gameId,, uint256 nonce) = _setupGameWithOpenPositions(player1, player2);

        // Record opening price
        (uint112 openingReserve0, uint112 openingReserve1,) = pair.getReserves();
        uint256 openingPrice = uint256(openingReserve0) * 1e18 / uint256(openingReserve1);

        address swapper = address(0x7);

        // For Short position, we want to decrease the price (token0/token1)
        // To decrease the price, we need to decrease reserve0 and increase reserve1
        // So we swap token1 for token0
        uint256 swapAmount = 10000 ether;
        vm.prank(owner);
        token1.transfer(swapper, swapAmount);

        // Calculate expected output amount based on reserves
        uint256 expectedOutputAmount = (uint256(openingReserve0) * swapAmount) / (uint256(openingReserve1) + swapAmount);

        vm.startPrank(swapper);
        token1.approve(address(pair), swapAmount);
        token1.transfer(address(pair), swapAmount);
        pair.swap(expectedOutputAmount, 0, swapper, "");
        vm.stopPrank();

        // Calculate closing price after the swap
        (uint112 closingReserve0, uint112 closingReserve1,) = pair.getReserves();
        uint256 closingPrice = uint256(closingReserve0) * 1e18 / uint256(closingReserve1);

        // Calculate expected PnL for a Short position (profit when price decreases)
        int256 expectedPnl = int256((openingPrice - closingPrice) * 10000 / openingPrice);

        // Expect PositionClosed event to be emitted with the correct PnL
        vm.expectEmit(true, true, true, true);
        emit GameContract.PositionClosed(
            gameId, player2, poolAddress, openingPrice, closingPrice, GameContract.Direction.Short, expectedPnl
        );

        // Close position as player2
        vm.prank(player2);
        gameContract.closePosition(gameId, GameContract.Direction.Short, nonce);
    }

    // Test failure when player is not in game
    function testClosePositionFailurePlayerNotInGame() public {
        address player1 = vm.addr(1);
        address player2 = vm.addr(2);
        address nonPlayer = vm.addr(4);

        (uint256 gameId, uint256 nonce,) = _setupGameWithOpenPositions(player1, player2);

        // Expect revert when a non-player tries to close a position
        vm.expectRevert(abi.encodeWithSignature("PlayerNotInGame()"));
        vm.prank(nonPlayer);
        gameContract.closePosition(gameId, GameContract.Direction.Long, nonce);
    }

    // Test failure when position is not open
    function testClosePositionFailurePositionNotOpen() public {
        address player1 = vm.addr(1);
        address player2 = vm.addr(2);

        (uint256 gameId, uint256 nonce,) = _setupGameWithOpenPositions(player1, player2);

        // Close position as player1
        vm.prank(player1);
        gameContract.closePosition(gameId, GameContract.Direction.Long, nonce);

        // Try to close position again
        vm.expectRevert(abi.encodeWithSignature("PositionNotOpen()"));
        vm.prank(player1);
        gameContract.closePosition(gameId, GameContract.Direction.Long, nonce);
    }

    // Test failure when hashed direction is invalid
    function testClosePositionFailureInvalidHashedDirection() public {
        address player1 = vm.addr(1);
        address player2 = vm.addr(2);

        (uint256 gameId,,) = _setupGameWithOpenPositions(player1, player2);

        // Try to close position with wrong direction
        vm.expectRevert(abi.encodeWithSignature("InvalidHashedDirection()"));
        vm.prank(player1);
        gameContract.closePosition(gameId, GameContract.Direction.Short, 12345);

        // Try to close position with wrong nonce
        vm.expectRevert(abi.encodeWithSignature("InvalidHashedDirection()"));
        vm.prank(player1);
        gameContract.closePosition(gameId, GameContract.Direction.Long, 99999);
    }
    // Helper function to set up a game that's ready for finishing

    function _setupGameReadyForFinishing(address player1, address player2)
        internal
        returns (uint256 gameId, uint256 nonce1, uint256 nonce2)
    {
        // Set up a game with open positions
        (gameId, nonce1, nonce2) = _setupGameWithOpenPositions(player1, player2);

        // Fast forward time past the game end timestamp
        // Game end timestamp is set to block.timestamp + 60 in joinGame
        vm.warp(block.timestamp + 61);

        return (gameId, nonce1, nonce2);
    }

    // Test that only players in the game can call finishGame
    function testFinishGameFailurePlayerNotInGame() public {
        address player1 = vm.addr(1);
        address player2 = vm.addr(2);
        address nonPlayer = vm.addr(4);

        (uint256 gameId,,) = _setupGameReadyForFinishing(player1, player2);

        // Expect revert when a non-player tries to finish the game
        vm.expectRevert(abi.encodeWithSignature("PlayerNotInGame()"));
        vm.prank(nonPlayer);
        gameContract.finishGame(gameId, GameContract.Direction.Long, 12345);
    }

    // Test that finishGame reverts if called before game end time
    function testFinishGameFailureGameNotYetEnded() public {
        address player1 = vm.addr(1);
        address player2 = vm.addr(2);

        (uint256 gameId, uint256 nonce1,) = _setupGameWithOpenPositions(player1, player2);

        // Expect revert when trying to finish the game before it has ended
        vm.expectRevert(abi.encodeWithSignature("GameNotYetEnded()"));
        vm.prank(player1);
        gameContract.finishGame(gameId, GameContract.Direction.Long, nonce1);
    }

    // Test that finishGame reverts if game is not in Started state
    function testFinishGameFailureGameNotInStartedState() public {
        // Setup: Add pool to whitelist
        vm.prank(owner);
        gameContract.addPoolToWhitelist(poolAddress, GameContract.StableToken.Token0);

        address player1 = vm.addr(1);

        // Setup: Create a game but don't start it (it remains in Created state)
        vm.deal(player1, 1 ether);
        vm.prank(player1);
        uint256 gameId = gameContract.createGame{value: 1 ether}(poolAddress);

        // Fast forward time past the game end timestamp (60 seconds is the default)
        vm.warp(block.timestamp + 61);

        // Expect revert when trying to finish a game that is not in Started state
        vm.expectRevert(abi.encodeWithSignature("GameNotInStartedState()"));
        vm.prank(player1);
        gameContract.finishGame(gameId, GameContract.Direction.Long, 12345);
    }

    // Test closing a player's position when calling finishGame
    function testFinishGameClosesPlayerPosition() public {
        address player1 = vm.addr(1);
        address player2 = vm.addr(2);

        (uint256 gameId, uint256 nonce1, uint256 nonce2) = _setupGameReadyForFinishing(player1, player2);

        // Record opening price
        (uint112 openingReserve0, uint112 openingReserve1,) = pair.getReserves();
        uint256 openingPrice = uint256(openingReserve0) * 1e18 / uint256(openingReserve1);

        address swapper = address(0x7);

        // For Long position, we want to increase the price (token0/token1)
        uint256 swapAmount = 10000 ether;
        vm.prank(owner);
        token0.transfer(swapper, swapAmount);

        // Calculate expected output amount based on reserves
        uint256 expectedOutputAmount = (uint256(openingReserve1) * swapAmount) / (uint256(openingReserve0) + swapAmount);

        vm.startPrank(swapper);
        token0.approve(address(pair), swapAmount);
        token0.transfer(address(pair), swapAmount);
        pair.swap(0, expectedOutputAmount, swapper, "");
        vm.stopPrank();

        // Calculate closing price after the swap
        (uint112 closingReserve0, uint112 closingReserve1,) = pair.getReserves();
        uint256 closingPrice = uint256(closingReserve0) * 1e18 / uint256(closingReserve1);

        // Calculate expected PnL for a Long position (profit when price increases)
        int256 expectedPnl = int256((closingPrice - openingPrice) * 10000 / openingPrice);

        // Expect PositionClosed event to be emitted with the correct PnL
        vm.expectEmit(true, true, true, true);
        emit GameContract.PositionClosed(
            gameId, player1, poolAddress, openingPrice, closingPrice, GameContract.Direction.Long, expectedPnl
        );

        // Call finishGame as player1
        vm.prank(player1);
        gameContract.finishGame(gameId, GameContract.Direction.Long, nonce1);

        vm.prank(player2);
        gameContract.finishGame(gameId, GameContract.Direction.Short, nonce2);

        assertEq(gameContract.activeGames(), 0, "activeGames should decrease");
    }

    // Test game completion when both players' positions are closed
    function testFinishGameCompletesGameWhenBothPositionsClosed() public {
        address player1 = vm.addr(1);
        address player2 = vm.addr(2);

        (uint256 gameId, uint256 nonce1, uint256 nonce2) = _setupGameReadyForFinishing(player1, player2);

        // Close player2's position first
        vm.prank(player2);
        gameContract.closePosition(gameId, GameContract.Direction.Short, nonce2);

        // Record player1's initial balance
        uint256 player1InitialBalance = player1.balance;

        // Expect GameFinished event to be emitted
        vm.expectEmit(true, true, false, false);
        emit GameContract.GameFinished(gameId, address(0), 0, 0); // We don't care about the exact values here

        // Call finishGame as player1
        vm.prank(player1);
        gameContract.finishGame(gameId, GameContract.Direction.Long, nonce1);
        assertEq(gameContract.activeGames(), 0, "activeGames should decrease");
    }

    // Test player1 wins and receives bet amount
    function testFinishGamePlayer1Wins() public {
        address player1 = vm.addr(1);
        address player2 = vm.addr(2);

        (uint256 gameId, uint256 nonce1, uint256 nonce2) = _setupGameReadyForFinishing(player1, player2);

        address swapper = address(0x7);

        // Make a swap that will result in player1 (Long) having a higher PnL than player2 (Short)
        // For Long position, we want to increase the price significantly
        uint256 swapAmount = 50000 ether;
        vm.prank(owner);
        token0.transfer(swapper, swapAmount);

        (uint112 reserve0, uint112 reserve1,) = pair.getReserves();
        uint256 expectedOutputAmount = (uint256(reserve1) * swapAmount) / (uint256(reserve0) + swapAmount);

        vm.startPrank(swapper);
        token0.approve(address(pair), swapAmount);
        token0.transfer(address(pair), swapAmount);
        pair.swap(0, expectedOutputAmount, swapper, "");
        vm.stopPrank();

        // Close player2's position
        vm.prank(player2);
        gameContract.closePosition(gameId, GameContract.Direction.Short, nonce2);

        // Record player1's initial balance
        uint256 player1InitialBalance = player1.balance;

        // Expect GameFinished event with player1 as winner
        vm.expectEmit(true, true, false, false);
        emit GameContract.GameFinished(gameId, player1, 0, 0); // PnL values will be calculated by the contract

        // Call finishGame as player1
        vm.prank(player1);
        gameContract.finishGame(gameId, GameContract.Direction.Long, nonce1);

        // Verify player1 received the bet amount minus fee (1.98 ether)
        assertEq(
            player1.balance, player1InitialBalance + 1.98 ether, "Player1 should receive both bet amounts minus fee"
        );
        assertEq(gameContract.activeGames(), 0, "activeGames should decrease");
    }

    // Test player2 wins and receives bet amount
    function testFinishGamePlayer2Wins() public {
        address player1 = vm.addr(1);
        address player2 = vm.addr(2);

        (uint256 gameId, uint256 nonce1, uint256 nonce2) = _setupGameReadyForFinishing(player1, player2);

        address swapper = address(0x7);

        // Make a swap that will result in player2 (Short) having a higher PnL than player1 (Long)
        // For Short position, we want to decrease the price significantly
        uint256 swapAmount = 50000 ether;
        vm.prank(owner);
        token1.transfer(swapper, swapAmount);

        (uint112 reserve0, uint112 reserve1,) = pair.getReserves();
        uint256 expectedOutputAmount = (uint256(reserve0) * swapAmount) / (uint256(reserve1) + swapAmount);

        vm.startPrank(swapper);
        token1.approve(address(pair), swapAmount);
        token1.transfer(address(pair), swapAmount);
        pair.swap(expectedOutputAmount, 0, swapper, "");
        vm.stopPrank();

        vm.prank(player1);
        gameContract.closePosition(gameId, GameContract.Direction.Long, nonce1);

        uint256 player2InitialBalance = player2.balance;

        // Expect GameFinished event with player2 as winner
        vm.expectEmit(true, true, false, false);
        emit GameContract.GameFinished(gameId, player2, 0, 0); // PnL values will be calculated by the contract

        // Call finishGame as player2
        vm.prank(player2);
        gameContract.finishGame(gameId, GameContract.Direction.Short, nonce2);

        // Verify player2 received the bet amount minus fee (1.98 ether)
        assertEq(player2.balance, player2InitialBalance + 1.98 ether, "Player2 should receive both bet amounts");
        assertEq(gameContract.activeGames(), 0, "activeGames should decrease");
    }

    // Test tie scenario where both players receive their bet back
    function testFinishGameTie() public {
        address player1 = vm.addr(1);
        address player2 = vm.addr(2);

        (uint256 gameId, uint256 nonce1, uint256 nonce2) = _setupGameReadyForFinishing(player1, player2);

        // Close both positions without changing the price, resulting in equal PnL (0)
        vm.prank(player1);
        gameContract.closePosition(gameId, GameContract.Direction.Long, nonce1);

        uint256 player1InitialBalance = player1.balance;
        uint256 player2InitialBalance = player2.balance;

        // Call finishGame as player2
        vm.prank(player2);
        gameContract.finishGame(gameId, GameContract.Direction.Short, nonce2);

        // Verify both players received their bet back
        assertEq(player1.balance, player1InitialBalance + 1 ether, "Player1 should receive their bet back");
        assertEq(player2.balance, player2InitialBalance + 1 ether, "Player2 should receive their bet back");
        assertEq(gameContract.activeGames(), 0, "activeGames should decrease");
    }

    // Test forceFinishGame called by backend address
    function testForceFinishGameByBackend() public {
        address player1 = vm.addr(1);
        address player2 = vm.addr(2);

        (uint256 gameId, uint256 nonce1, uint256 nonce2) = _setupGameWithOpenPositions(player1, player2);

        uint256 player1InitialBalance = player1.balance;
        uint256 player2InitialBalance = player2.balance;

        address swapper = address(0x7);

        // Make a swap that will result in player1 (Long) having a higher PnL than player2 (Short)
        // Use a much larger swap amount to ensure the price changes significantly
        uint256 swapAmount = 500000 ether;
        vm.prank(owner);
        token0.transfer(swapper, swapAmount);

        (uint112 reserve0, uint112 reserve1,) = pair.getReserves();
        uint256 expectedOutputAmount = (uint256(reserve1) * swapAmount) / (uint256(reserve0) + swapAmount);

        vm.startPrank(swapper);
        token0.approve(address(pair), swapAmount);
        token0.transfer(address(pair), swapAmount);
        pair.swap(0, expectedOutputAmount, swapper, "");
        vm.stopPrank();

        // Advance the block timestamp to ensure the game has ended
        vm.warp(block.timestamp + 61);

        // Call forceFinishGame as backend
        vm.prank(gameContract.backendAddress());
        gameContract.forceFinishGame(gameId, GameContract.Direction.Long, nonce1, GameContract.Direction.Short, nonce2);

        // We don't check the event directly, just verify that player1 received both bet amounts
        // which indicates player1 is the winner

        // Verify player1 received the bet amount minus fee (1.98 ether)
        assertEq(player1.balance, player1InitialBalance + 1.98 ether, "Player1 should receive both bet amounts");
        assertEq(gameContract.activeGames(), 0, "activeGames should decrease");
        assertEq(gameContract.collectedFees(), 0.02 ether, "collectedFees should be increased");

        uint256 ownerInitialBalance = owner.balance;
        vm.prank(owner);
        gameContract.withdrawFee();
        assertEq(owner.balance, ownerInitialBalance + 0.02 ether, "Owner should receive fees");
    }

    // Test forceFinishGame fails when called by non-backend before game end
    function testForceFinishGameFailureBeforeEnd() public {
        address player1 = vm.addr(1);
        address player2 = vm.addr(2);

        (uint256 gameId, uint256 nonce1, uint256 nonce2) = _setupGameWithOpenPositions(player1, player2);

        // Call forceFinishGame as a random address (not backend) before game end time
        address randomAddress = address(0x9);
        vm.expectRevert(abi.encodeWithSignature("GameNotYetEnded()"));
        vm.prank(randomAddress);
        gameContract.forceFinishGame(gameId, GameContract.Direction.Long, nonce1, GameContract.Direction.Short, nonce2);
    }

    // Test forceFinishGame fails when game is not in Started state
    function testForceFinishGameFailureNotInStartedState() public {
        // Setup: Add pool to whitelist
        vm.prank(owner);
        gameContract.addPoolToWhitelist(poolAddress, GameContract.StableToken.Token0);

        address player1 = vm.addr(1);
        address player2 = vm.addr(2);

        // Setup: Create a game but don't start it (game will be in Created state)
        vm.deal(player1, 1 ether);
        vm.prank(player1);
        uint256 gameId = gameContract.createGame{value: 1 ether}(poolAddress);

        // Setup: Generate backend private key and address
        uint256 backendPrivateKey = 3;
        address backendAddr = vm.addr(backendPrivateKey);
        vm.prank(owner);
        gameContract.updateBackendAddress(backendAddr);

        // Advance the block timestamp to ensure the game has "ended" (even though it hasn't started)
        vm.warp(block.timestamp + 3600);

        // Create nonces for the test
        uint256 nonce1 = 12345;
        uint256 nonce2 = 67890;

        // Expect revert when trying to force finish a game not in Started state
        vm.expectRevert(abi.encodeWithSignature("GameNotInStartedState()"));
        vm.prank(backendAddr);
        gameContract.forceFinishGame(gameId, GameContract.Direction.Long, nonce1, GameContract.Direction.Short, nonce2);
    }

    function testNonOwnerCantWithdrawFee() public {
        vm.deal(user, 1 ether);
        vm.prank(user);

        vm.expectRevert("OwnableUnauthorizedAccount(0x0000000000000000000000000000000000000001)");
        gameContract.withdrawFee();
    }
}
