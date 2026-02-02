// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Script} from "forge-std/Script.sol";
import {console2} from "forge-std/console2.sol";

import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";

import {PriceLoggerHook} from "../src/PriceLoggerHook.sol";

contract DeployPriceLogger is Script {
    function run() external {
        // Uniswap v4 PoolManager address (e.g., Sepolia)
        address poolManagerAddress = vm.envAddress("POOL_MANAGER_ADDRESS");

        console2.log("Deploying PriceLoggerHook...");
        console2.log("PoolManager:", poolManagerAddress);

        vm.startBroadcast();

        PriceLoggerHook hook = new PriceLoggerHook(IPoolManager(poolManagerAddress));

        vm.stopBroadcast();

        console2.log("\n=== Deployment Complete ===");
        console2.log("PriceLoggerHook:", address(hook));
        console2.log("PoolStateReader (inside hook):", address(hook.stateReader()));
    }
}
