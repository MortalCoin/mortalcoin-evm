// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.13;

import {Script, console} from "forge-std/Script.sol";
import {GameContract} from "../src/GameContract.sol";

contract GameContractScript is Script {
    GameContract public gameContract;

    function setUp() public {}

    function run() public {
        vm.startBroadcast();

        gameContract = new GameContract();

        vm.stopBroadcast();
    }
}
