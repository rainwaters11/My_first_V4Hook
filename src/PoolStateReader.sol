// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";

/// @title PoolStateReader
/// @notice Helper contract to read pool state from Uniswap v4
contract PoolStateReader {
    using StateLibrary for IPoolManager;
    using PoolIdLibrary for PoolKey;

    IPoolManager public immutable poolManager;

    constructor(IPoolManager _poolManager) {
        poolManager = _poolManager;
    }

    /// @notice Get current price and tick for a pool
    /// @param key The pool key
    /// @return sqrtPriceX96 Current sqrt price
    /// @return tick Current tick
    /// @return liquidity Current liquidity
    function getPoolPrice(PoolKey memory key)
        external
        view
        returns (uint160 sqrtPriceX96, int24 tick, uint128 liquidity)
    {
        PoolId poolId = key.toId();

        uint24 protocolFee;
        uint24 lpFee;
        (sqrtPriceX96, tick, protocolFee, lpFee) = poolManager.getSlot0(poolId);

        liquidity = poolManager.getLiquidity(poolId);
    }

    /// @notice Get detailed pool state
    function getPoolState(PoolKey memory key)
        external
        view
        returns (
            uint160 sqrtPriceX96,
            int24 tick,
            uint24 protocolFee,
            uint24 lpFee,
            uint128 liquidity,
            uint256 feeGrowthGlobal0,
            uint256 feeGrowthGlobal1
        )
    {
        PoolId poolId = key.toId();

        (sqrtPriceX96, tick, protocolFee, lpFee) = poolManager.getSlot0(poolId);
        liquidity = poolManager.getLiquidity(poolId);
        (feeGrowthGlobal0, feeGrowthGlobal1) = poolManager.getFeeGrowthGlobals(poolId);
    }
}
