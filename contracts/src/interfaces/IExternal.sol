// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

/// @notice A launch token whose holders earn rewards over time (the shape Montra launch tokens on Elysium declare).
interface ILaunchToken {
    /// @return What the token pays its holders in; the zero address means native HYPE.
    function rewardAsset() external view returns (address);
    /// @notice Pays everything the caller is owed to `to`.
    function claimRewards(address to) external returns (uint256 amount);
}

/// @notice The wrapped native token (WHYPE on Elysium).
interface IWrappedNative {
    function deposit() external payable;
    function withdraw(uint256 amount) external;
}

/// @notice Uniswap v4's pool key, with Currency and IHooks written as plain addresses (same ABI).
struct PoolKey {
    address currency0;
    address currency1;
    uint24 fee;
    int24 tickSpacing;
    address hooks;
}

/// @notice Uniswap v4's swap parameters (same ABI as v4-core's SwapParams).
struct SwapParams {
    bool zeroForOne;
    int256 amountSpecified; // negative: exact input; positive: exact output
    uint160 sqrtPriceLimitX96;
}

/// @notice The subset of Uniswap v4's pool manager the zap calls.
interface IPoolManager {
    function unlock(bytes calldata data) external returns (bytes memory);
    function swap(PoolKey memory key, SwapParams memory params, bytes calldata hookData) external returns (int256);
    function sync(address currency) external;
    function settle() external payable returns (uint256 paid);
    function take(address currency, address to, uint256 amount) external;
}

/// @notice A pool of the Uniswap v3 shape (Uniswap v3, Ramses CL and their forks).
interface IV3Pool {
    function swap(address recipient, bool zeroForOne, int256 amountSpecified, uint160 sqrtPriceLimitX96, bytes calldata data)
        external
        returns (int256 amount0, int256 amount1);
}
