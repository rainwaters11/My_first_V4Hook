// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Script} from "forge-std/Script.sol";
import {console2} from "forge-std/console2.sol";
import {Vm} from "forge-std/Vm.sol";

import {MockERC20} from "solmate/src/test/utils/mocks/MockERC20.sol";

import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {Currency, CurrencyLibrary} from "@uniswap/v4-core/src/types/Currency.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {LiquidityAmounts} from "@uniswap/v4-core/test/utils/LiquidityAmounts.sol";
import {Constants} from "@uniswap/v4-core/test/utils/Constants.sol";

import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {IPositionManager} from "@uniswap/v4-periphery/src/interfaces/IPositionManager.sol";
import {Actions} from "@uniswap/v4-periphery/src/libraries/Actions.sol";

import {IPermit2} from "permit2/src/interfaces/IPermit2.sol";
import {IUniswapV4Router04} from "hookmate/interfaces/router/IUniswapV4Router04.sol";

/// @notice End-to-end local script: create pool with deployed PriceLoggerHook, add liquidity, swap, and surface PriceLogged events.
contract TestPriceLoggerScript is Script {
    using CurrencyLibrary for Currency;

    struct Addresses {
        address hookAddress;
        IPoolManager poolManager;
        IPositionManager positionManager;
        IUniswapV4Router04 swapRouter;
        IPermit2 permit2;
    }

    // Defaults (override via env vars if desired)
    address constant DEFAULT_POOL_MANAGER = 0x0D9BAf34817Fccd3b3068768E5d20542B66424A5;
    address constant DEFAULT_POSITION_MANAGER = 0x90aAE8e3C8dF1d226431D0C2C7feAaa775fAF86C;
    address constant DEFAULT_SWAP_ROUTER = 0xB61598fa7E856D43384A8fcBBAbF2Aa6aa044FfC;

    // Permit2 is canonical on all chains.
    address constant PERMIT2 = 0x000000000022D473030F116dDEE9F6B43aC78BA3;

    // Your deployed hook address (must already have BEFORE_SWAP flag encoded)
    address constant DEFAULT_PRICE_LOGGER_HOOK = 0x4B32cC2cF3Ad67E1bf4841f27Ef9FB8A79390080;

    // Pool configuration
    uint24 constant LP_FEE = 3000;
    int24 constant TICK_SPACING = 60;
    uint160 constant STARTING_PRICE = uint160(1 << 96); // 1:1 in Q64.96

    uint256 constant TOKEN0_AMOUNT = 100e18;
    uint256 constant TOKEN1_AMOUNT = 100e18;

    bytes32 constant PRICE_LOGGED_TOPIC0 = keccak256("PriceLogged(bytes32,uint160,int24,uint128)");

    function run() external {
        Addresses memory addrs = _loadAddresses();
        console2.log("Using PoolManager:", address(addrs.poolManager));
        console2.log("Using PositionManager:", address(addrs.positionManager));
        console2.log("Using SwapRouter:", address(addrs.swapRouter));
        console2.log("Using Hook:", addrs.hookAddress);

        vm.startBroadcast();

        bytes memory hookData = Constants.ZERO_BYTES;
        PoolKey memory poolKey = _deployTokensBuildPoolKeyAndApprove(addrs);
        _initializePoolAndAddLiquidity(addrs, poolKey, hookData);
        _swapAndPrint(addrs, poolKey, hookData);

        vm.stopBroadcast();

        console2.log("Done.");
    }

    function _loadAddresses() internal view returns (Addresses memory addrs) {
        addrs.hookAddress = vm.envOr("PRICE_LOGGER_HOOK", DEFAULT_PRICE_LOGGER_HOOK);
        addrs.poolManager = IPoolManager(vm.envOr("POOL_MANAGER", DEFAULT_POOL_MANAGER));
        addrs.positionManager = IPositionManager(vm.envOr("POSITION_MANAGER", DEFAULT_POSITION_MANAGER));
        addrs.swapRouter = IUniswapV4Router04(payable(vm.envOr("SWAP_ROUTER", DEFAULT_SWAP_ROUTER)));
        addrs.permit2 = IPermit2(PERMIT2);
    }

    function _deployTokensBuildPoolKeyAndApprove(Addresses memory addrs) internal returns (PoolKey memory poolKey) {
        // Deploy two test tokens + mint to broadcaster
        MockERC20 tokenA = new MockERC20("TokenA", "TKA", 18);
        MockERC20 tokenB = new MockERC20("TokenB", "TKB", 18);
        tokenA.mint(msg.sender, 10_000_000 ether);
        tokenB.mint(msg.sender, 10_000_000 ether);

        // Sort into currency0/currency1 address order (required by v4)
        (MockERC20 token0, MockERC20 token1) = address(tokenA) < address(tokenB) ? (tokenA, tokenB) : (tokenB, tokenA);

        // Approvals: PositionManager uses Permit2; SwapRouter pulls via ERC20 allowance
        _approveForV4(
            token0, addrs.permit2, address(addrs.positionManager), address(addrs.poolManager), address(addrs.swapRouter)
        );
        _approveForV4(
            token1, addrs.permit2, address(addrs.positionManager), address(addrs.poolManager), address(addrs.swapRouter)
        );

        poolKey = PoolKey({
            currency0: Currency.wrap(address(token0)),
            currency1: Currency.wrap(address(token1)),
            fee: LP_FEE,
            tickSpacing: TICK_SPACING,
            hooks: IHooks(addrs.hookAddress)
        });
    }

    function _initializePoolAndAddLiquidity(Addresses memory addrs, PoolKey memory poolKey, bytes memory hookData)
        internal
    {
        // Full-range position
        int24 tickLower = TickMath.minUsableTick(TICK_SPACING);
        int24 tickUpper = TickMath.maxUsableTick(TICK_SPACING);
        uint160 sqrtPriceLower = TickMath.getSqrtPriceAtTick(tickLower);
        uint160 sqrtPriceUpper = TickMath.getSqrtPriceAtTick(tickUpper);

        uint128 liquidity = LiquidityAmounts.getLiquidityForAmounts(
            STARTING_PRICE, sqrtPriceLower, sqrtPriceUpper, TOKEN0_AMOUNT, TOKEN1_AMOUNT
        );

        (bytes memory actions, bytes[] memory mintParams) = _mintLiquidityParams(
            poolKey, tickLower, tickUpper, liquidity, TOKEN0_AMOUNT + 1, TOKEN1_AMOUNT + 1, msg.sender, hookData
        );

        bytes[] memory calls = new bytes[](2);
        calls[0] =
            abi.encodeWithSelector(addrs.positionManager.initializePool.selector, poolKey, STARTING_PRICE, hookData);
        calls[1] = abi.encodeWithSelector(
            addrs.positionManager.modifyLiquidities.selector, abi.encode(actions, mintParams), block.timestamp + 3600
        );

        addrs.positionManager.multicall(calls);
    }

    function _swapAndPrint(Addresses memory addrs, PoolKey memory poolKey, bytes memory hookData) internal {
        vm.recordLogs();

        addrs.swapRouter
            .swapExactTokensForTokens({
                amountIn: 1e18,
                amountOutMin: 0,
                zeroForOne: true,
                poolKey: poolKey,
                hookData: hookData,
                receiver: msg.sender,
                deadline: block.timestamp + 30
            });

        Vm.Log[] memory entries = vm.getRecordedLogs();
        _printPriceLogged(entries, addrs.hookAddress);
    }

    function _approveForV4(
        MockERC20 token,
        IPermit2 permit2,
        address positionManager,
        address poolManager,
        address swapRouter
    ) internal {
        token.approve(address(permit2), type(uint256).max);
        token.approve(swapRouter, type(uint256).max);

        permit2.approve(address(token), positionManager, type(uint160).max, type(uint48).max);
        permit2.approve(address(token), poolManager, type(uint160).max, type(uint48).max);
    }

    function _mintLiquidityParams(
        PoolKey memory poolKey,
        int24 tickLower,
        int24 tickUpper,
        uint256 liquidity,
        uint256 amount0Max,
        uint256 amount1Max,
        address recipient,
        bytes memory hookData
    ) internal pure returns (bytes memory actions, bytes[] memory params) {
        actions = abi.encodePacked(
            uint8(Actions.MINT_POSITION), uint8(Actions.SETTLE_PAIR), uint8(Actions.SWEEP), uint8(Actions.SWEEP)
        );

        params = new bytes[](4);
        params[0] = abi.encode(poolKey, tickLower, tickUpper, liquidity, amount0Max, amount1Max, recipient, hookData);
        params[1] = abi.encode(poolKey.currency0, poolKey.currency1);
        params[2] = abi.encode(poolKey.currency0, recipient);
        params[3] = abi.encode(poolKey.currency1, recipient);
    }

    function _printPriceLogged(Vm.Log[] memory entries, address hookAddress) internal view {
        bool found;
        for (uint256 i = 0; i < entries.length; i++) {
            Vm.Log memory logEntry = entries[i];
            if (logEntry.emitter != hookAddress) continue;
            if (logEntry.topics.length == 0) continue;
            if (logEntry.topics[0] != PRICE_LOGGED_TOPIC0) continue;

            found = true;
            bytes32 poolId = logEntry.topics.length > 1 ? logEntry.topics[1] : bytes32(0);
            (uint160 sqrtPriceX96, int24 tick, uint128 liquidity) = abi.decode(logEntry.data, (uint160, int24, uint128));

            console2.log("\n=== PriceLogged ===");
            console2.logBytes32(poolId);
            console2.log("sqrtPriceX96:", uint256(sqrtPriceX96));
            console2.log("tick:", int256(tick));
            console2.log("liquidity:", uint256(liquidity));
        }

        if (!found) {
            console2.log("\nNo PriceLogged events found in recorded logs.");
            console2.log("(Ensure the pool hooks address matches the deployed PriceLoggerHook.)");
        }
    }
}
