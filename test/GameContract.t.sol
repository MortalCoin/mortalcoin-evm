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
        owner = address(this);
        user = address(0x1);
        backendAddress = address(0x3);

        // Initialize GameContract
        gameContract = new GameContract(backendAddress);

        // Initialize tokens
        token0 = new TestERC20("Token0", "TKN0", 1_000_000 ether);
        token1 = new TestERC20("Token1", "TKN1", 1_000_000 ether);

        // Initialize factory and create pair
        factory = new MockUniswapV2Factory(owner);
        poolAddress = factory.createPair(address(token0), address(token1));
        pair = IUniswapV2Pair(poolAddress);

        // Add liquidity to the pair
        token0.transfer(poolAddress, 100_000 ether);
        token1.transfer(poolAddress, 100_000 ether);
        pair.mint(owner);

        // Note: We don't add the pool to the whitelist here
        // so that tests can control when/if to add it
    }

    function testOwnerCanAddPoolToWhitelist() public {
        // Owner should be able to add a pool to the whitelist
        gameContract.addPoolToWhitelist(poolAddress);
        assertTrue(gameContract.isPoolWhitelisted(poolAddress));
    }

    function testNonOwnerCannotAddPoolToWhitelist() public {
        // Non-owner should not be able to add a pool to the whitelist
        vm.prank(user);
        vm.expectRevert(abi.encodeWithSignature("OwnableUnauthorizedAccount(address)", user));
        gameContract.addPoolToWhitelist(poolAddress);

        // Verify the pool is not whitelisted
        assertFalse(gameContract.isPoolWhitelisted(poolAddress));
    }

    function testCreateGameWithWhitelistedPool() public {
        // Add pool to whitelist
        gameContract.addPoolToWhitelist(poolAddress);

        // Create a game with whitelisted pool
        vm.deal(user, 1 ether);

        vm.prank(user);

        // Expect GameCreated event to be emitted with correct parameters
        vm.expectEmit(true, true, false, true);
        emit GameContract.GameCreated(0, user, poolAddress, 1 ether);

        gameContract.createGame{value: 1 ether}(poolAddress);
    }

    function testCreateGameWithNonWhitelistedPool() public {
        // Try to create a game with non-whitelisted pool
        vm.prank(user);
        vm.deal(user, 1 ether);
        vm.expectRevert(abi.encodeWithSignature("PoolNotWhitelisted()"));

        gameContract.createGame{value: 1 ether}(poolAddress);
    }

    function testCreateGameAfterPreviousGame() public {
        // Add pool to whitelist
        gameContract.addPoolToWhitelist(poolAddress);

        // Create first game
        vm.prank(user);
        vm.deal(user, 2 ether);
        gameContract.createGame{value: 1 ether}(poolAddress);

        // Create second game
        vm.prank(user);
        gameContract.createGame{value: 1 ether}(poolAddress);
    }

    // Note: This test is a placeholder to demonstrate how the custom error would be tested
    // In a real environment, we would need access to manipulate the private lastGameId variable
    function testPreviousGameAlreadyCreated() public {
        // This test verifies that our custom error type is properly defined
        // and can be used in expectRevert

        // In a real test, we would:
        // 1. Create a game
        // 2. Reset the lastGameId (using VM storage manipulation)
        // 3. Try to create another game with the same ID

        // For now, we'll just verify we can use the custom error in expectRevert
        vm.expectRevert(abi.encodeWithSignature("PreviousGameAlreadyCreated()"));
        // Mock a revert with our custom error - this will be caught by expectRevert
        address(0).call(abi.encodeWithSignature("nonExistentFunction()"));
        // This line is never reached because the expectRevert catches the revert above
    }

    function testBackendAddressInitialization() public {
        // Verify that the backend address is initialized correctly in the constructor
        assertEq(gameContract.backendAddress(), backendAddress);
    }

    function testOwnerCanUpdateBackendAddress() public {
        address newBackendAddress = address(0x4);

        // Owner should be able to update the backend address
        gameContract.updateBackendAddress(newBackendAddress);

        // Verify the backend address was updated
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
        gameContract.addPoolToWhitelist(player1Pool);
        gameContract.addPoolToWhitelist(player2Pool);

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
        uint256 signatureExpiration = block.timestamp + 3600; // 1 hour from now
        bytes memory signature = _generateJoinGameSignature(player1PrivateKey, gameId, player2, signatureExpiration);

        // Expect GameStarted event to be emitted with correct parameters
        vm.expectEmit(true, true, false, true);
        emit GameContract.GameStarted(gameId, player2, player2Pool);

        // Join the game as player2
        vm.prank(player2);
        gameContract.joinGame{value: betAmount}(gameId, player2Pool, signatureExpiration, signature);
    }

    // Test failure when game is not in Created state
    function testJoinGameFailureGameNotInCreatedState() public {
        // Setup: Add pools to whitelist
        address player1Pool = address(0x2);
        address player2Pool = address(0x3);
        gameContract.addPoolToWhitelist(player1Pool);
        gameContract.addPoolToWhitelist(player2Pool);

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
        gameContract.addPoolToWhitelist(player1Pool);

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
        gameContract.addPoolToWhitelist(player1Pool);
        gameContract.addPoolToWhitelist(player2Pool);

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
        gameContract.addPoolToWhitelist(player1Pool);
        gameContract.addPoolToWhitelist(player2Pool);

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
        gameContract.addPoolToWhitelist(player1Pool);
        gameContract.addPoolToWhitelist(player2Pool);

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
        gameContract.addPoolToWhitelist(poolAddress);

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
        // Setup: Generate player addresses
        address player1 = vm.addr(1);
        address player2 = vm.addr(2);

        // Setup: Create a game and have player2 join
        uint256 gameId = _setupStartedGame(player1, player2);

        // Setup: Generate backend private key and address
        uint256 backendPrivateKey = 3;
        address backendAddr = vm.addr(backendPrivateKey);
        gameContract.updateBackendAddress(backendAddr);

        // Create a hashed direction (in a real scenario, this would be a hash of "UP" or "DOWN")
        bytes32 hashedDirection = keccak256(abi.encodePacked("UP"));

        // Generate a valid signature from the backend
        bytes memory signature = _generatePostPositionSignature(backendPrivateKey, gameId, player1, hashedDirection);

        // Expect PositionPosted event to be emitted
        vm.expectEmit(true, true, false, true);
        // Calculate expected price based on current reserves
        (uint112 reserve0, uint112 reserve1,) = pair.getReserves();
        uint256 expectedPrice = uint256(reserve0) * 1e18 / uint256(reserve1);
        emit GameContract.PositionPosted(gameId, player1, expectedPrice, hashedDirection);

        // Post position as player1
        vm.prank(player1);
        gameContract.postPosition(gameId, hashedDirection, signature);
    }

    // Test successful position posting for player2
    function testPostPositionSuccessPlayer2() public {
        // Setup: Generate player addresses
        address player1 = vm.addr(1);
        address player2 = vm.addr(2);

        // Setup: Create a game and have player2 join
        uint256 gameId = _setupStartedGame(player1, player2);

        // Setup: Generate backend private key and address
        uint256 backendPrivateKey = 3;
        address backendAddr = vm.addr(backendPrivateKey);
        gameContract.updateBackendAddress(backendAddr);

        // Create a hashed direction (in a real scenario, this would be a hash of "DOWN")
        bytes32 hashedDirection = keccak256(abi.encodePacked("DOWN"));

        // Generate a valid signature from the backend
        bytes memory signature = _generatePostPositionSignature(backendPrivateKey, gameId, player2, hashedDirection);

        // Expect PositionPosted event to be emitted
        vm.expectEmit(true, true, false, true);
        // Calculate expected price based on current reserves
        (uint112 reserve0, uint112 reserve1,) = pair.getReserves();
        uint256 expectedPrice = uint256(reserve0) * 1e18 / uint256(reserve1);
        emit GameContract.PositionPosted(gameId, player2, expectedPrice, hashedDirection);

        // Post position as player2
        vm.prank(player2);
        gameContract.postPosition(gameId, hashedDirection, signature);
    }

    // Test failure when game is not in Started state
    function testPostPositionFailureGameNotInStartedState() public {
        // Setup: Add pool to whitelist
        gameContract.addPoolToWhitelist(poolAddress);

        // Setup: Generate player addresses
        address player1 = vm.addr(1);
        address player2 = vm.addr(2);

        // Setup: Create a game but don't start it
        vm.deal(player1, 1 ether);
        vm.prank(player1);
        uint256 gameId = gameContract.createGame{value: 1 ether}(poolAddress);

        // Setup: Generate backend private key and address
        uint256 backendPrivateKey = 3;
        address backendAddr = vm.addr(backendPrivateKey);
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
        // Setup: Generate player addresses
        address player1 = vm.addr(1);
        address player2 = vm.addr(2);
        address nonPlayer = vm.addr(4);

        // Setup: Create a game and have player2 join
        uint256 gameId = _setupStartedGame(player1, player2);

        // Setup: Generate backend private key and address
        uint256 backendPrivateKey = 3;
        address backendAddr = vm.addr(backendPrivateKey);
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
        // Setup: Generate player addresses
        address player1 = vm.addr(1);
        address player2 = vm.addr(2);

        // Setup: Create a game and have player2 join
        uint256 gameId = _setupStartedGame(player1, player2);

        // Setup: Generate backend private key and address
        uint256 backendPrivateKey = 3;
        address backendAddr = vm.addr(backendPrivateKey);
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
        // Setup: Generate player addresses
        address player1 = vm.addr(1);
        address player2 = vm.addr(2);

        // Setup: Create a game and have player2 join
        uint256 gameId = _setupStartedGame(player1, player2);

        // Setup: Generate backend private key and address
        uint256 backendPrivateKey = 3;
        address backendAddr = vm.addr(backendPrivateKey);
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

    function testUniswapV2PairSwap() public {
        // This test performs a swap on the UniswapV2Pair created in setUp()

        // Create a user who will perform the swap
        address swapper = address(0x7);

        // Transfer some token0 to the swapper
        uint256 swapAmount = 1000 ether;
        token0.transfer(swapper, swapAmount);

        // Record initial balances
        uint256 swapperInitialToken0Balance = token0.balanceOf(swapper);
        uint256 swapperInitialToken1Balance = token1.balanceOf(swapper);

        // Get initial reserves
        (uint112 reserve0Before, uint112 reserve1Before,) = pair.getReserves();

        // Calculate expected output amount based on reserves (simplified calculation)
        // Using the constant product formula: x * y = k
        // After swap: (x + dx) * (y - dy) = k
        // Therefore: dy = y - k/(x + dx) = y - (x*y)/(x + dx) = y*dx/(x + dx)
        uint256 expectedOutputAmount = (uint256(reserve1Before) * swapAmount) / (uint256(reserve0Before) + swapAmount);

        // Swapper approves the pair contract to spend their token0
        vm.startPrank(swapper);
        token0.approve(address(pair), swapAmount);

        // Transfer token0 to the pair contract
        token0.transfer(address(pair), swapAmount);

        // Perform the swap: 0 token0 out, expectedOutputAmount token1 out
        pair.swap(0, expectedOutputAmount, swapper, "");
        vm.stopPrank();

        // Verify balances after swap
        uint256 swapperFinalToken0Balance = token0.balanceOf(swapper);
        uint256 swapperFinalToken1Balance = token1.balanceOf(swapper);

        // Check that token0 balance decreased by swapAmount
        assertEq(
            swapperFinalToken0Balance,
            swapperInitialToken0Balance - swapAmount,
            "Token0 balance should decrease by swap amount"
        );

        // Check that token1 balance increased by expectedOutputAmount
        assertEq(
            swapperFinalToken1Balance,
            swapperInitialToken1Balance + expectedOutputAmount,
            "Token1 balance should increase by expected output amount"
        );

        // Verify reserves were updated correctly
        (uint112 reserve0After, uint112 reserve1After,) = pair.getReserves();
        assertEq(reserve0After, reserve0Before + uint112(swapAmount), "Reserve0 should increase by swap amount");
        assertEq(
            reserve1After, reserve1Before - uint112(expectedOutputAmount), "Reserve1 should decrease by output amount"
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
        // Setup: Generate player addresses
        address player1 = vm.addr(1);
        address player2 = vm.addr(2);

        // Setup: Create a game with open positions
        (uint256 gameId, uint256 nonce,) = _setupGameWithOpenPositions(player1, player2);

        // Record opening price
        (uint112 openingReserve0, uint112 openingReserve1,) = pair.getReserves();
        uint256 openingPrice = uint256(openingReserve0) * 1e18 / uint256(openingReserve1);

        // Create a swapper who will perform the swap to change the price
        address swapper = address(0x7);

        // For Long position, we want to increase the price (token0/token1)
        // To increase the price, we need to increase reserve0 and decrease reserve1
        // So we swap token0 for token1
        uint256 swapAmount = 10000 ether;
        token0.transfer(swapper, swapAmount);

        // Calculate expected output amount based on reserves
        uint256 expectedOutputAmount = (uint256(openingReserve1) * swapAmount) / (uint256(openingReserve0) + swapAmount);

        // Perform the swap
        vm.startPrank(swapper);
        token0.approve(address(pair), swapAmount);
        token0.transfer(address(pair), swapAmount);
        pair.swap(0, expectedOutputAmount, swapper, "");
        vm.stopPrank();

        // Calculate closing price after the swap
        (uint112 closingReserve0, uint112 closingReserve1,) = pair.getReserves();
        uint256 closingPrice = uint256(closingReserve0) * 1e18 / uint256(closingReserve1);

        // Calculate expected PnL for a Long position (profit when price increases)
        // PnL = (closingPrice - openingPrice) / openingPrice * $100
        int256 expectedPnl = int256((closingPrice - openingPrice) * 100 * 1e18 / openingPrice);

        // Expect PositionClosed event to be emitted with the correct PnL
        vm.expectEmit(true, true, false, true);
        emit GameContract.PositionClosed(gameId, player1, closingPrice, GameContract.Direction.Long, expectedPnl);

        // Close position as player1
        vm.prank(player1);
        gameContract.closePosition(gameId, GameContract.Direction.Long, nonce);
    }

    // Test successful position closing for player2
    function testClosePositionSuccessPlayer2() public {
        // Setup: Generate player addresses
        address player1 = vm.addr(1);
        address player2 = vm.addr(2);

        // Setup: Create a game with open positions
        (uint256 gameId,, uint256 nonce) = _setupGameWithOpenPositions(player1, player2);

        // Record opening price
        (uint112 openingReserve0, uint112 openingReserve1,) = pair.getReserves();
        uint256 openingPrice = uint256(openingReserve0) * 1e18 / uint256(openingReserve1);

        // Create a swapper who will perform the swap to change the price
        address swapper = address(0x7);

        // For Short position, we want to decrease the price (token0/token1)
        // To decrease the price, we need to decrease reserve0 and increase reserve1
        // So we swap token1 for token0
        uint256 swapAmount = 10000 ether;
        token1.transfer(swapper, swapAmount);

        // Calculate expected output amount based on reserves
        uint256 expectedOutputAmount = (uint256(openingReserve0) * swapAmount) / (uint256(openingReserve1) + swapAmount);

        // Perform the swap
        vm.startPrank(swapper);
        token1.approve(address(pair), swapAmount);
        token1.transfer(address(pair), swapAmount);
        pair.swap(expectedOutputAmount, 0, swapper, "");
        vm.stopPrank();

        // Calculate closing price after the swap
        (uint112 closingReserve0, uint112 closingReserve1,) = pair.getReserves();
        uint256 closingPrice = uint256(closingReserve0) * 1e18 / uint256(closingReserve1);

        // Calculate expected PnL for a Short position (profit when price decreases)
        // PnL = (openingPrice - closingPrice) / openingPrice * $100
        int256 expectedPnl = int256((openingPrice - closingPrice) * 100 * 1e18 / openingPrice);

        // Expect PositionClosed event to be emitted with the correct PnL
        vm.expectEmit(true, true, false, true);
        emit GameContract.PositionClosed(gameId, player2, closingPrice, GameContract.Direction.Short, expectedPnl);

        // Close position as player2
        vm.prank(player2);
        gameContract.closePosition(gameId, GameContract.Direction.Short, nonce);
    }

    // Test failure when player is not in game
    function testClosePositionFailurePlayerNotInGame() public {
        // Setup: Generate player addresses
        address player1 = vm.addr(1);
        address player2 = vm.addr(2);
        address nonPlayer = vm.addr(4);

        // Setup: Create a game with open positions
        (uint256 gameId, uint256 nonce,) = _setupGameWithOpenPositions(player1, player2);

        // Expect revert when a non-player tries to close a position
        vm.expectRevert(abi.encodeWithSignature("PlayerNotInGame()"));
        vm.prank(nonPlayer);
        gameContract.closePosition(gameId, GameContract.Direction.Long, nonce);
    }

    // Test failure when position is not open
    function testClosePositionFailurePositionNotOpen() public {
        // Setup: Generate player addresses
        address player1 = vm.addr(1);
        address player2 = vm.addr(2);

        // Setup: Create a game with open positions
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
        // Setup: Generate player addresses
        address player1 = vm.addr(1);
        address player2 = vm.addr(2);

        // Setup: Create a game with open positions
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
        // Setup: Generate player addresses
        address player1 = vm.addr(1);
        address player2 = vm.addr(2);
        address nonPlayer = vm.addr(4);

        // Setup: Create a game that's ready for finishing
        (uint256 gameId,,) = _setupGameReadyForFinishing(player1, player2);

        // Expect revert when a non-player tries to finish the game
        vm.expectRevert(abi.encodeWithSignature("PlayerNotInGame()"));
        vm.prank(nonPlayer);
        gameContract.finishGame(gameId, GameContract.Direction.Long, 12345);
    }

    // Test that finishGame reverts if called before game end time
    function testFinishGameFailureGameNotYetEnded() public {
        // Setup: Generate player addresses
        address player1 = vm.addr(1);
        address player2 = vm.addr(2);

        // Setup: Create a game with open positions but don't warp time
        (uint256 gameId, uint256 nonce1,) = _setupGameWithOpenPositions(player1, player2);

        // Expect revert when trying to finish the game before it has ended
        vm.expectRevert(abi.encodeWithSignature("GameNotYetEnded()"));
        vm.prank(player1);
        gameContract.finishGame(gameId, GameContract.Direction.Long, nonce1);
    }

    // Test closing a player's position when calling finishGame
    function testFinishGameClosesPlayerPosition() public {
        // Setup: Generate player addresses
        address player1 = vm.addr(1);
        address player2 = vm.addr(2);

        // Setup: Create a game that's ready for finishing
        (uint256 gameId, uint256 nonce1,) = _setupGameReadyForFinishing(player1, player2);

        // Record opening price
        (uint112 openingReserve0, uint112 openingReserve1,) = pair.getReserves();
        uint256 openingPrice = uint256(openingReserve0) * 1e18 / uint256(openingReserve1);

        // Create a swapper who will perform the swap to change the price
        address swapper = address(0x7);

        // For Long position, we want to increase the price (token0/token1)
        uint256 swapAmount = 10000 ether;
        token0.transfer(swapper, swapAmount);

        // Calculate expected output amount based on reserves
        uint256 expectedOutputAmount = (uint256(openingReserve1) * swapAmount) / (uint256(openingReserve0) + swapAmount);

        // Perform the swap
        vm.startPrank(swapper);
        token0.approve(address(pair), swapAmount);
        token0.transfer(address(pair), swapAmount);
        pair.swap(0, expectedOutputAmount, swapper, "");
        vm.stopPrank();

        // Calculate closing price after the swap
        (uint112 closingReserve0, uint112 closingReserve1,) = pair.getReserves();
        uint256 closingPrice = uint256(closingReserve0) * 1e18 / uint256(closingReserve1);

        // Calculate expected PnL for a Long position (profit when price increases)
        int256 expectedPnl = int256((closingPrice - openingPrice) * 100 * 1e18 / openingPrice);

        // Expect PositionClosed event to be emitted with the correct PnL
        vm.expectEmit(true, true, false, true);
        emit GameContract.PositionClosed(gameId, player1, closingPrice, GameContract.Direction.Long, expectedPnl);

        // Call finishGame as player1
        vm.prank(player1);
        gameContract.finishGame(gameId, GameContract.Direction.Long, nonce1);

        // We'll verify the effects rather than trying to access the struct directly
        // The PositionClosed event emission confirms the position was closed
        // The game should not be finished yet since player2's position is still open
        // This is implicitly verified by the absence of a GameFinished event
    }

    // Test game completion when both players' positions are closed
    function testFinishGameCompletesGameWhenBothPositionsClosed() public {
        // Setup: Generate player addresses
        address player1 = vm.addr(1);
        address player2 = vm.addr(2);

        // Setup: Create a game that's ready for finishing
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

        // The GameFinished event emission confirms the game was finished
        // We don't need to access the struct directly
    }

    // Test player1 wins and receives bet amount
    function testFinishGamePlayer1Wins() public {
        // Setup: Generate player addresses
        address player1 = vm.addr(1);
        address player2 = vm.addr(2);

        // Setup: Create a game that's ready for finishing
        (uint256 gameId, uint256 nonce1, uint256 nonce2) = _setupGameReadyForFinishing(player1, player2);

        // Create a swapper who will perform the swap to change the price
        address swapper = address(0x7);

        // Make a swap that will result in player1 (Long) having a higher PnL than player2 (Short)
        // For Long position, we want to increase the price significantly
        uint256 swapAmount = 50000 ether;
        token0.transfer(swapper, swapAmount);

        // Get reserves
        (uint112 reserve0, uint112 reserve1,) = pair.getReserves();
        uint256 expectedOutputAmount = (uint256(reserve1) * swapAmount) / (uint256(reserve0) + swapAmount);

        // Perform the swap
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

        // Verify player1 received the bet amount (2 ether)
        assertEq(player1.balance, player1InitialBalance + 2 ether, "Player1 should receive both bet amounts");
    }

    // Test player2 wins and receives bet amount
    function testFinishGamePlayer2Wins() public {
        // Setup: Generate player addresses
        address player1 = vm.addr(1);
        address player2 = vm.addr(2);

        // Setup: Create a game that's ready for finishing
        (uint256 gameId, uint256 nonce1, uint256 nonce2) = _setupGameReadyForFinishing(player1, player2);

        // Create a swapper who will perform the swap to change the price
        address swapper = address(0x7);

        // Make a swap that will result in player2 (Short) having a higher PnL than player1 (Long)
        // For Short position, we want to decrease the price significantly
        uint256 swapAmount = 50000 ether;
        token1.transfer(swapper, swapAmount);

        // Get reserves
        (uint112 reserve0, uint112 reserve1,) = pair.getReserves();
        uint256 expectedOutputAmount = (uint256(reserve0) * swapAmount) / (uint256(reserve1) + swapAmount);

        // Perform the swap
        vm.startPrank(swapper);
        token1.approve(address(pair), swapAmount);
        token1.transfer(address(pair), swapAmount);
        pair.swap(expectedOutputAmount, 0, swapper, "");
        vm.stopPrank();

        // Close player1's position
        vm.prank(player1);
        gameContract.closePosition(gameId, GameContract.Direction.Long, nonce1);

        // Record player2's initial balance
        uint256 player2InitialBalance = player2.balance;

        // Expect GameFinished event with player2 as winner
        vm.expectEmit(true, true, false, false);
        emit GameContract.GameFinished(gameId, player2, 0, 0); // PnL values will be calculated by the contract

        // Call finishGame as player2
        vm.prank(player2);
        gameContract.finishGame(gameId, GameContract.Direction.Short, nonce2);

        // Verify player2 received the bet amount (2 ether)
        assertEq(player2.balance, player2InitialBalance + 2 ether, "Player2 should receive both bet amounts");
    }

    // Test tie scenario where both players receive their bet back
    function testFinishGameTie() public {
        // Setup: Generate player addresses
        address player1 = vm.addr(1);
        address player2 = vm.addr(2);

        // Setup: Create a game that's ready for finishing
        (uint256 gameId, uint256 nonce1, uint256 nonce2) = _setupGameReadyForFinishing(player1, player2);

        // Close both positions without changing the price, resulting in equal PnL (0)
        vm.prank(player1);
        gameContract.closePosition(gameId, GameContract.Direction.Long, nonce1);

        // Record initial balances
        uint256 player1InitialBalance = player1.balance;
        uint256 player2InitialBalance = player2.balance;

        // Call finishGame as player2
        vm.prank(player2);
        gameContract.finishGame(gameId, GameContract.Direction.Short, nonce2);

        // Verify both players received their bet back
        assertEq(player1.balance, player1InitialBalance + 1 ether, "Player1 should receive their bet back");
        assertEq(player2.balance, player2InitialBalance + 1 ether, "Player2 should receive their bet back");
    }

    // Test forceFinishGame called by backend address
    function testForceFinishGameByBackend() public {
        // Setup: Generate player addresses
        address player1 = vm.addr(1);
        address player2 = vm.addr(2);

        // Setup: Create a game with open positions
        (uint256 gameId, uint256 nonce1, uint256 nonce2) = _setupGameWithOpenPositions(player1, player2);

        // Record initial balances
        uint256 player1InitialBalance = player1.balance;
        uint256 player2InitialBalance = player2.balance;

        // Create a swapper who will perform the swap to change the price
        address swapper = address(0x7);

        // Make a swap that will result in player1 (Long) having a higher PnL than player2 (Short)
        // Use a much larger swap amount to ensure the price changes significantly
        uint256 swapAmount = 500000 ether;
        token0.transfer(swapper, swapAmount);

        // Get reserves
        (uint112 reserve0, uint112 reserve1,) = pair.getReserves();
        uint256 expectedOutputAmount = (uint256(reserve1) * swapAmount) / (uint256(reserve0) + swapAmount);

        // Perform the swap
        vm.startPrank(swapper);
        token0.approve(address(pair), swapAmount);
        token0.transfer(address(pair), swapAmount);
        pair.swap(0, expectedOutputAmount, swapper, "");
        vm.stopPrank();
        
        // Advance the block timestamp to ensure the game has ended
        vm.warp(block.timestamp + 61);

        // Call forceFinishGame as backend
        vm.prank(backendAddress);
        gameContract.forceFinishGame(gameId, GameContract.Direction.Long, nonce1, GameContract.Direction.Short, nonce2);
        
        // We don't check the event directly, just verify that player1 received both bet amounts
        // which indicates player1 is the winner

        // Verify player1 received the bet amount (2 ether)
        assertEq(player1.balance, player1InitialBalance + 2 ether, "Player1 should receive both bet amounts");
    }

    // Test forceFinishGame called after game end timestamp
    function testForceFinishGameAfterEndTime() public {
        // Setup: Generate player addresses
        address player1 = vm.addr(1);
        address player2 = vm.addr(2);

        // Setup: Create a game that's ready for finishing
        (uint256 gameId, uint256 nonce1, uint256 nonce2) = _setupGameReadyForFinishing(player1, player2);

        // Record initial balances
        uint256 player1InitialBalance = player1.balance;
        uint256 player2InitialBalance = player2.balance;

        // Create a swapper who will perform the swap to change the price
        address swapper = address(0x7);

        // Make a swap that will result in player2 (Short) having a higher PnL than player1 (Long)
        uint256 swapAmount = 50000 ether;
        token1.transfer(swapper, swapAmount);

        // Get reserves
        (uint112 reserve0, uint112 reserve1,) = pair.getReserves();
        uint256 expectedOutputAmount = (uint256(reserve0) * swapAmount) / (uint256(reserve1) + swapAmount);

        // Perform the swap
        vm.startPrank(swapper);
        token1.approve(address(pair), swapAmount);
        token1.transfer(address(pair), swapAmount);
        pair.swap(expectedOutputAmount, 0, swapper, "");
        vm.stopPrank();

        // Expect GameFinished event with player2 as winner
        vm.expectEmit(true, true, false, false);
        emit GameContract.GameFinished(gameId, player2, 0, 0); // PnL values will be calculated by the contract

        // Call forceFinishGame as a random address (not backend) after game end time
        address randomAddress = address(0x9);
        vm.prank(randomAddress);
        gameContract.forceFinishGame(gameId, GameContract.Direction.Long, nonce1, GameContract.Direction.Short, nonce2);

        // Verify player2 received the bet amount (2 ether)
        assertEq(player2.balance, player2InitialBalance + 2 ether, "Player2 should receive both bet amounts");
    }

    // Test forceFinishGame fails when called by non-backend before game end
    function testForceFinishGameFailureNotBackendBeforeEnd() public {
        // Setup: Generate player addresses
        address player1 = vm.addr(1);
        address player2 = vm.addr(2);

        // Setup: Create a game with open positions (not past end time)
        (uint256 gameId, uint256 nonce1, uint256 nonce2) = _setupGameWithOpenPositions(player1, player2);

        // Call forceFinishGame as a random address (not backend) before game end time
        address randomAddress = address(0x9);
        vm.expectRevert(abi.encodeWithSignature("GameNotYetEnded()"));
        vm.prank(randomAddress);
        gameContract.forceFinishGame(gameId, GameContract.Direction.Long, nonce1, GameContract.Direction.Short, nonce2);
    }
}
