// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {PoolKey} from "./IExternal.sol";

/// @title ICompositeZap
/// @notice HYPE to composite shares and back in one call. Each asset has a path of steps from native HYPE: Uniswap v4
///         pools, the one-for-one wrap into WHYPE, and pools of the Uniswap v3 shape (Ramses CL and the like), all
///         settled inside one unlock of Uniswap v4's pool manager. One bound per asset, end to end.
/// @dev A key with tickSpacing != 0 is a v4 pool. tickSpacing == 0, fee == 0, hooks == 0 and the pair (native HYPE,
///      WHYPE) is the wrap key. tickSpacing == 0, fee == 0, hooks != 0 is an outside key: hooks is the address of a
///      pool of the Uniswap v3 shape whose two tokens are currency0 < currency1, neither native. Anything else is
///      refused with BadRoute.
interface ICompositeZap {
    struct Buy {
        address composite; // not trusted, not checked against any factory
        uint256 shares; // minted exactly
        PoolKey[][] routes; // routes[i]: the path of assets[i], keys in order from native HYPE to it; empty for WHYPE
        uint256[] maxSpend; // the most HYPE asset i may cost over its whole path; for WHYPE, the most to wrap
        address to; // receives the shares and everything left over, unspent HYPE included
        uint256 deadline; // the last second, by block.timestamp, at which the call may land
    }

    struct Sell {
        address composite;
        uint256 shares; // pulled from msg.sender, which must have approved the zap
        uint256 skipMask; // passed to redeem: these assets stay in the composite
        uint256[] minAssets; // passed to redeem untouched
        PoolKey[][] routes; // routes[i]: a path as in Buy, or empty: empty for WHYPE, empty otherwise means "in kind"
        uint256[] minOut; // the least HYPE asset i must fetch; zero for an asset in kind or skipped
        address to; // receives everything the call yields
        uint256 deadline;
    }

    event ZappedIn(address indexed composite, address indexed payer, address indexed to, uint256 shares, uint256 spent);
    event ZappedOut(address indexed composite, address indexed owner, address indexed to, uint256 shares, uint256 out);

    error Expired(uint256 deadline);
    error BadLength();
    error BadRecipient();
    error BadRoute(uint256 index);
    error PartialFill(uint256 index);
    error NotPool();
    error Slipped(uint256 index, uint256 amount, uint256 bound);
    error Short(uint256 sent, uint256 needed);
    error NotPoolManager();
    error UnexpectedNative();
    error NativeRefused();
    error NoCode(address account);
    error Reentered();

    function zapIn(Buy calldata b) external payable returns (uint256[] memory spent);
    function zapOut(Sell calldata s) external returns (uint256[] memory amounts, uint256[] memory out);
    function poolManager() external view returns (address);
    function wrapped() external view returns (address);
}
