// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";

import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {CurrencyLibrary, Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {LiquidityAmounts} from "@uniswap/v4-core/test/utils/LiquidityAmounts.sol";
import {IPositionManager} from "@uniswap/v4-periphery/src/interfaces/IPositionManager.sol";
import {Constants} from "@uniswap/v4-core/test/utils/Constants.sol";

import {EasyPosm} from "./utils/libraries/EasyPosm.sol";

import {PoolStateReader} from "../src/PoolStateReader.sol";
import {BaseTest} from "./utils/BaseTest.sol";

contract PoolStateReaderTest is BaseTest {
    using EasyPosm for IPositionManager;
    using PoolIdLibrary for PoolKey;
    using CurrencyLibrary for Currency;
    using StateLibrary for IPoolManager;

    Currency currency0;
    Currency currency1;

    PoolKey poolKey;
    PoolId poolId;

    PoolStateReader reader;

    function setUp() public {
        deployArtifactsAndLabel();
        (currency0, currency1) = deployCurrencyPair();

        // No hook needed for reading state
        poolKey = PoolKey(currency0, currency1, 3000, 60, IHooks(address(0)));
        poolId = poolKey.toId();

        poolManager.initialize(poolKey, Constants.SQRT_PRICE_1_1);

        reader = new PoolStateReader(poolManager);
    }

    function test_ReadInitialState() public view {
        (uint160 sqrtPriceX96, int24 tick, uint128 liquidity) = reader.getPoolPrice(poolKey);
        assertEq(sqrtPriceX96, Constants.SQRT_PRICE_1_1);
        assertEq(liquidity, 0);

        (
            uint160 sqrtPriceX96Full,
            int24 tickFull,
            uint24 protocolFee,
            uint24 lpFee,
            uint128 liquidityFull,
            uint256 feeGrowthGlobal0,
            uint256 feeGrowthGlobal1
        ) = reader.getPoolState(poolKey);

        assertEq(sqrtPriceX96Full, sqrtPriceX96);
        assertEq(tickFull, tick);
        assertEq(liquidityFull, liquidity);

        // sanity: globals should be empty on a brand new pool
        assertEq(feeGrowthGlobal0, 0);
        assertEq(feeGrowthGlobal1, 0);

        // protocol fee defaults to 0
        assertEq(protocolFee, 0);

        // for a non-dynamic fee pool, lpFee should equal the PoolKey fee
        assertEq(lpFee, poolKey.fee);
    }

    function test_ReadStateAfterAddingLiquidity() public {
        int24 tickLower = TickMath.minUsableTick(poolKey.tickSpacing);
        int24 tickUpper = TickMath.maxUsableTick(poolKey.tickSpacing);

        uint128 liquidityAmount = 100e18;

        (uint256 amount0Expected, uint256 amount1Expected) = LiquidityAmounts.getAmountsForLiquidity(
            Constants.SQRT_PRICE_1_1,
            TickMath.getSqrtPriceAtTick(tickLower),
            TickMath.getSqrtPriceAtTick(tickUpper),
            liquidityAmount
        );

        positionManager.mint(
            poolKey,
            tickLower,
            tickUpper,
            liquidityAmount,
            amount0Expected + 1,
            amount1Expected + 1,
            address(this),
            block.timestamp,
            Constants.ZERO_BYTES
        );

        (,, uint128 liquidityAfter) = reader.getPoolPrice(poolKey);
        assertGt(liquidityAfter, 0);

        // cross-check the reader against the underlying state library getter
        uint128 directLiquidity = poolManager.getLiquidity(poolId);
        assertEq(liquidityAfter, directLiquidity);
    }
}
