// SPDX-License-Identifier: MIT
pragma solidity ^0.8.13;

import {Test, console} from "forge-std/Test.sol";
import {GameContract} from "../src/GameContract.sol";
import {ECDSA} from "lib/openzeppelin-contracts/contracts/utils/cryptography/ECDSA.sol";
import {MessageHashUtils} from "lib/openzeppelin-contracts/contracts/utils/cryptography/MessageHashUtils.sol";
import {TestERC20} from "./mocks/TestERC20.sol";
import {MockUniswapV2Factory} from "./mocks/MockUniswapV2Factory.sol";
import {MockUniswapV2Pair} from "./mocks/MockUniswapV2Pair.sol";
import {IUniswapV2Pair} from "./interfaces/IUniswapV2Pair.sol";

contract ForceFinishGameTest is Test {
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

    // Helper function to generate a hashed direction for position
    function _generateHashedDirection(uint256 gameId, GameContract.Direction direction, uint256 nonce)
        internal
        pure
        returns (bytes32)
    {
        return keccak256(abi.encode(gameId, direction, nonce));
    }

    function testForceFinishGameWithSpecificParameters() public {
        // 1. Increase gameId up to 96
        vm.prank(owner);
        gameContract.addPoolToWhitelist(poolAddress, GameContract.StableToken.Token0);

        // Create 96 games to reach gameId 96
        for (uint256 i = 0; i < 96; i++) {
            address player = address(uint160(0x1000 + i));
            vm.deal(player, 1 ether);
            vm.prank(player);
            gameContract.createGame{value: 1 ether}(poolAddress);
        }

        // Verify we've reached gameId 96
        assertEq(gameContract.currentGameId(), 96, "GameId should be 96");

        // 2. Create game with gameId 96
        address player1 = vm.addr(1);
        address player2 = vm.addr(2);
        
        vm.deal(player1, 1 ether);
        vm.prank(player1);
        uint256 gameId = gameContract.createGame{value: 1 ether}(poolAddress);
        
        // Verify the gameId is 96
        assertEq(gameId, 96, "GameId should be 96");

        // Player2 joins the game
        vm.deal(player2, 1 ether);
        uint256 signatureExpiration = block.timestamp + 3600;
        uint256 player1PrivateKey = 1;
        bytes memory joinSignature = _generateJoinGameSignature(player1PrivateKey, gameId, player2, signatureExpiration);
        
        vm.prank(player2);
        gameContract.joinGame{value: 1 ether}(gameId, poolAddress, signatureExpiration, joinSignature);

        // 3. Post position for player1
        // Setup backend address
        uint256 backendPrivateKey = 3;
        address backendAddr = vm.addr(backendPrivateKey);
        vm.prank(owner);
        gameContract.updateBackendAddress(backendAddr);

        // Create the specific nonce required by the test
        uint256 nonce = 268151085223606200;
        
        // Create hashed direction for player1 (Long)
        bytes32 player1HashedDirection = _generateHashedDirection(gameId, GameContract.Direction.Long, nonce);
        
        // Generate valid signature from the backend
        bytes memory signature = _generatePostPositionSignature(backendPrivateKey, gameId, player1, player1HashedDirection);
        
        // Post position as player1
        vm.prank(player1);
        gameContract.postPosition(gameId, player1HashedDirection, signature);

        // Advance the block timestamp to ensure the game has ended
        vm.warp(block.timestamp + 61);

        // 4. Call forceFinishGame with the specified parameters
        // Log the hashed direction
        bytes32 hashedDirection = keccak256(abi.encode(gameId, GameContract.Direction.Long, nonce));
        console.logBytes32(hashedDirection);
        
        // Call forceFinishGame as backend
        vm.prank(backendAddr);
        gameContract.forceFinishGame(
            96, // GameId
            GameContract.Direction.Long, // Direction
            nonce, // Nonce
            GameContract.Direction.Short, // Player2 direction (not important for this test)
            123456 // Player2 nonce (not important for this test)
        );
    }
}