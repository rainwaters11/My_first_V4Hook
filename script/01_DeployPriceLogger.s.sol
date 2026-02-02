// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Script} from "forge-std/Script.sol";
import {console2} from "forge-std/console2.sol";

import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {HookMiner} from "@uniswap/v4-periphery/src/utils/HookMiner.sol";

import {PriceLoggerHook} from "../src/PriceLoggerHook.sol";

contract DeployPriceLogger is Script {
    // Canonical CREATE2 deployer used by Foundry for salted deployments.
    address constant FOUNDRY_CREATE2_FACTORY = 0x4e59b44847b379578588920cA78FbF26c0B4956C;

    // Local Anvil PoolManager (from your DeployLocalV4 output)
    address constant LOCAL_POOL_MANAGER = 0x0D9BAf34817Fccd3b3068768E5d20542B66424A5;

    function run() external {
        IPoolManager poolManager = IPoolManager(LOCAL_POOL_MANAGER);

        console2.log("Deploying PriceLoggerHook...");
        console2.log("PoolManager:", address(poolManager));

        // Hook contracts must have specific flags encoded in the address.
        uint160 flags = uint160(Hooks.BEFORE_SWAP_FLAG);

        // Mine a salt that will produce a hook address with the correct flags.
        bytes memory constructorArgs = abi.encode(poolManager);
        (address expectedHookAddress, bytes32 salt) =
            HookMiner.find(FOUNDRY_CREATE2_FACTORY, flags, type(PriceLoggerHook).creationCode, constructorArgs);

        console2.log("Expected hook address:", expectedHookAddress);
        console2.logBytes32(salt);

        vm.startBroadcast();
        PriceLoggerHook hook = new PriceLoggerHook{salt: salt}(poolManager);
        vm.stopBroadcast();

        require(address(hook) == expectedHookAddress, "DeployPriceLogger: Hook Address Mismatch");

        console2.log("\n=== Deployment Complete ===");
        console2.log("PriceLoggerHook:", address(hook));
        console2.log("StateReader:", address(hook.stateReader()));
    }
}
