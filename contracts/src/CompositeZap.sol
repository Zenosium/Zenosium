// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {SafeCast} from "@openzeppelin/contracts/utils/math/SafeCast.sol";

import {IComposite} from "./interfaces/IComposite.sol";
import {ICompositeZap} from "./interfaces/ICompositeZap.sol";
import {IPoolManager, IV3Pool, IWrappedNative, PoolKey, SwapParams} from "./interfaces/IExternal.sol";

/// @title CompositeZap
/// @notice Buys every asset of a composite with native HYPE and mints the shares, or redeems shares and sells the
///         assets for HYPE, in one call. It has no owner, no storage and no fee, and no privilege in any composite: it
///         mints and redeems as any caller does. The caller picks the pools; the contract checks a path's shape and
///         holds each asset to the caller's bound, end to end.
/// @dev Every swap runs inside one unlock of the Uniswap v4 pool manager. A buy runs each path backwards from the
///      asset with exact output at every step; a sale runs it forwards from the asset with exact input. Path
///      currencies net to zero inside the pool manager; the zap never holds them between steps.
contract CompositeZap is ICompositeZap {
    using SafeERC20 for IERC20;
    using SafeCast for uint256;

    address internal constant NATIVE = address(0);
    uint160 internal constant MIN_SQRT_LIMIT = 4295128739 + 1;
    uint160 internal constant MAX_SQRT_LIMIT = 1461446703485210103287273052203988822378723970342 - 1;

    // Transient slots: the call lock, the one outside pool allowed to call back, what it is paid in, whether the
    // payment is wrapped on the spot, and what was paid.
    bytes32 internal constant LOCK_SLOT = 0x0f7c1f1f4a6c8b8e2a1d4d7e8a5d2c1b0e9f8a7b6c5d4e3f2a1b0c9d8e7f6a51;
    bytes32 internal constant POOL_SLOT = 0x0f7c1f1f4a6c8b8e2a1d4d7e8a5d2c1b0e9f8a7b6c5d4e3f2a1b0c9d8e7f6a52;
    bytes32 internal constant TOKEN_SLOT = 0x0f7c1f1f4a6c8b8e2a1d4d7e8a5d2c1b0e9f8a7b6c5d4e3f2a1b0c9d8e7f6a53;
    bytes32 internal constant INLINE_SLOT = 0x0f7c1f1f4a6c8b8e2a1d4d7e8a5d2c1b0e9f8a7b6c5d4e3f2a1b0c9d8e7f6a54;
    bytes32 internal constant PAID_SLOT = 0x0f7c1f1f4a6c8b8e2a1d4d7e8a5d2c1b0e9f8a7b6c5d4e3f2a1b0c9d8e7f6a55;

    uint8 internal constant V4 = 0;
    uint8 internal constant WRAP = 1;
    uint8 internal constant OUTSIDE = 2;

    IPoolManager internal immutable _pm;
    /// @inheritdoc ICompositeZap
    address public immutable wrapped;

    constructor(address poolManager_, address wrapped_) {
        if (poolManager_.code.length == 0) revert NoCode(poolManager_);
        if (wrapped_.code.length == 0) revert NoCode(wrapped_);
        _pm = IPoolManager(poolManager_);
        wrapped = wrapped_;
    }

    /// @inheritdoc ICompositeZap
    function poolManager() external view returns (address) {
        return address(_pm);
    }

    // ------------------------------------------------------------------------------------------------------------
    // Buy
    // ------------------------------------------------------------------------------------------------------------

    /// @inheritdoc ICompositeZap
    function zapIn(Buy calldata b) external payable returns (uint256[] memory spent) {
        _enter();
        if (block.timestamp > b.deadline) revert Expired(b.deadline);
        _checkRecipient(b.to);
        uint256 base = address(this).balance - msg.value;

        IComposite k = IComposite(b.composite);
        address[] memory list = k.assets();
        uint256 n = list.length;
        if (b.routes.length != n || b.maxSpend.length != n) revert BadLength();
        for (uint256 i; i < n; ++i) {
            _checkPath(i, list[i], b.routes[i], true);
        }

        uint256 mask = k.claimMask();
        if (mask != 0) k.harvest(mask);
        uint256[] memory need = k.previewMint(b.shares);
        if (need.length != n) revert BadLength();

        // Every asset but WHYPE, along its path, inside one unlock.
        bytes memory res = _pm.unlock(abi.encode(true, abi.encode(list, need, b.routes, msg.value)));
        (spent) = abi.decode(res, (uint256[]));
        uint256 total;
        for (uint256 i; i < n; ++i) {
            total += spent[i];
        }

        // A reward that landed during the swaps is asked for by the mint: take it into account for WHYPE.
        if (mask != 0) {
            k.harvest(mask);
            need = k.previewMint(b.shares);
            if (need.length != n) revert BadLength();
        }
        for (uint256 i; i < n; ++i) {
            if (list[i] == wrapped && need[i] != 0) {
                IWrappedNative(wrapped).deposit{value: need[i]}();
                spent[i] = need[i];
                total += need[i];
            }
            if (spent[i] > b.maxSpend[i]) revert Slipped(i, spent[i], b.maxSpend[i]);
        }
        if (total > msg.value) revert Short(msg.value, total);

        // Exact approvals: the mint may take what it asked for and nothing the zap happens to hold besides.
        for (uint256 i; i < n; ++i) {
            if (IERC20(list[i]).balanceOf(address(this)) < need[i]) revert PartialFill(i);
            IERC20(list[i]).forceApprove(b.composite, need[i]);
        }
        k.mint(b.shares, b.to, need);
        for (uint256 i; i < n; ++i) {
            IERC20(list[i]).forceApprove(b.composite, 0);
        }

        _finish(list, 0, b.to, base);
        emit ZappedIn(b.composite, msg.sender, b.to, b.shares, total);
        _exit();
    }

    // ------------------------------------------------------------------------------------------------------------
    // Sell
    // ------------------------------------------------------------------------------------------------------------

    /// @inheritdoc ICompositeZap
    function zapOut(Sell calldata s) external returns (uint256[] memory amounts, uint256[] memory out) {
        _enter();
        if (block.timestamp > s.deadline) revert Expired(s.deadline);
        _checkRecipient(s.to);
        uint256 base = address(this).balance;

        IComposite k = IComposite(s.composite);
        address[] memory list = k.assets();
        uint256 n = list.length;
        if (s.routes.length != n || s.minOut.length != n || s.minAssets.length != n) revert BadLength();
        for (uint256 i; i < n; ++i) {
            _checkPath(i, list[i], s.routes[i], false);
        }

        uint256[] memory before = new uint256[](n);
        for (uint256 i; i < n; ++i) {
            if (s.skipMask & (1 << i) == 0) before[i] = IERC20(list[i]).balanceOf(address(this));
        }
        IERC20(s.composite).safeTransferFrom(msg.sender, address(this), s.shares);
        k.redeem(s.shares, address(this), s.skipMask, s.minAssets);

        amounts = new uint256[](n);
        for (uint256 i; i < n; ++i) {
            if (s.skipMask & (1 << i) != 0) continue;
            uint256 b = IERC20(list[i]).balanceOf(address(this));
            amounts[i] = b > before[i] ? b - before[i] : 0;
        }

        bytes memory res = _pm.unlock(abi.encode(false, abi.encode(list, amounts, s.routes, s.skipMask)));
        (out) = abi.decode(res, (uint256[]));

        uint256 total;
        for (uint256 i; i < n; ++i) {
            if (s.skipMask & (1 << i) == 0 && list[i] == wrapped && amounts[i] != 0) {
                IWrappedNative(wrapped).withdraw(amounts[i]);
                out[i] = amounts[i];
            }
            if (out[i] < s.minOut[i]) revert Slipped(i, out[i], s.minOut[i]);
            total += out[i];
        }

        _finish(list, s.skipMask, s.to, base);
        emit ZappedOut(s.composite, msg.sender, s.to, s.shares, total);
        _exit();
    }

    // ------------------------------------------------------------------------------------------------------------
    // Pool manager and outside pool callbacks
    // ------------------------------------------------------------------------------------------------------------

    /// @notice The pool manager's call back into the zap's own unlock.
    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        if (msg.sender != address(_pm)) revert NotPoolManager();
        (bool isBuy, bytes memory inner) = abi.decode(data, (bool, bytes));
        return isBuy ? _buyAll(inner) : _sellAll(inner);
    }

    /// @notice An outside pool's call back for its payment, during the zap's swap in it. Only that pool, once.
    function uniswapV3SwapCallback(int256 amount0, int256 amount1, bytes calldata) external {
        address pool = address(uint160(_tload(POOL_SLOT)));
        if (pool == address(0) || msg.sender != pool) revert NotPool();
        _tstore(POOL_SLOT, 0);
        int256 m = amount0 > amount1 ? amount0 : amount1;
        if (m <= 0) return;
        uint256 owed = uint256(m);
        if (_tload(INLINE_SLOT) != 0) {
            // Pay WHYPE wrapped on the spot from native HYPE the pool manager lends, so the payment does not lean on
            // what WHYPE the pool manager happens to hold.
            _pm.take(NATIVE, address(this), owed);
            IWrappedNative(wrapped).deposit{value: owed}();
            IERC20(wrapped).safeTransfer(pool, owed);
        } else {
            _pm.take(address(uint160(_tload(TOKEN_SLOT))), pool, owed);
        }
        _tstore(PAID_SLOT, owed);
    }

    /// @notice Accepts native HYPE from the pool manager and the wrapped token only.
    receive() external payable {
        if (msg.sender != address(_pm) && msg.sender != wrapped) revert UnexpectedNative();
    }

    // ------------------------------------------------------------------------------------------------------------
    // Inside the unlock
    // ------------------------------------------------------------------------------------------------------------

    function _buyAll(bytes memory inner) internal returns (bytes memory) {
        (address[] memory list, uint256[] memory need, PoolKey[][] memory routes, uint256 budget) =
            abi.decode(inner, (address[], uint256[], PoolKey[][], uint256));
        uint256 n = list.length;
        uint256[] memory spent = new uint256[](n);
        // Pay the whole budget in first, so no step ever takes native HYPE the pool manager holds for others.
        if (budget != 0) _settleNative(budget);
        uint256 total;
        for (uint256 i; i < n; ++i) {
            if (list[i] == wrapped || need[i] == 0) continue;
            spent[i] = _buyPath(i, routes[i], list[i], need[i]);
            total += spent[i];
        }
        for (uint256 i; i < n; ++i) {
            if (list[i] == wrapped || need[i] == 0) continue;
            _pm.take(list[i], address(this), need[i]);
        }
        if (total > budget) revert Short(budget, total);
        if (budget != total) _pm.take(NATIVE, address(this), budget - total);
        return abi.encode(spent);
    }

    function _sellAll(bytes memory inner) internal returns (bytes memory) {
        (address[] memory list, uint256[] memory amounts, PoolKey[][] memory routes, uint256 skipMask) =
            abi.decode(inner, (address[], uint256[], PoolKey[][], uint256));
        uint256 n = list.length;
        uint256[] memory out = new uint256[](n);
        uint256 total;
        for (uint256 i; i < n; ++i) {
            if (skipMask & (1 << i) != 0 || routes[i].length == 0 || amounts[i] == 0) continue;
            // Pay the asset in first: every step after it spends what the pool manager credits.
            _pm.sync(list[i]);
            IERC20(list[i]).safeTransfer(address(_pm), amounts[i]);
            uint256 paid = _pm.settle();
            out[i] = _sellPath(i, routes[i], list[i], paid);
            total += out[i];
        }
        if (total != 0) _pm.take(NATIVE, address(this), total);
        return abi.encode(out);
    }

    /// @dev Pays native HYPE into the pool manager. Resetting the synced currency first keeps a currency some hook or
    ///      outside pool left synced from turning the native settle into a revert.
    function _settleNative(uint256 amount) internal {
        _pm.sync(NATIVE);
        _pm.settle{value: amount}();
    }

    /// @dev Produces exactly `amount` of `asset` as a credit in the pool manager; returns the native HYPE it cost.
    function _buyPath(uint256 i, PoolKey[] memory keys, address asset, uint256 amount) internal returns (uint256) {
        uint256 want = amount;
        address cur = asset;
        uint256 j = keys.length;
        while (j != 0) {
            --j;
            PoolKey memory key = keys[j];
            uint8 kind = _kind(key, i);
            address from = key.currency0 == cur ? key.currency1 : key.currency0;
            if (kind == V4) {
                bool zeroForOne = from == key.currency0;
                int256 d = _pm.swap(
                    key, SwapParams(zeroForOne, want.toInt256(), zeroForOne ? MIN_SQRT_LIMIT : MAX_SQRT_LIMIT), ""
                );
                (int256 inD, int256 outD) = _split(d, zeroForOne);
                if (outD < 0 || uint256(outD) != want || inD > 0) revert PartialFill(i);
                want = uint256(-inD);
            } else if (kind == WRAP) {
                if (cur == wrapped) {
                    _pm.take(NATIVE, address(this), want);
                    IWrappedNative(wrapped).deposit{value: want}();
                    _pm.sync(wrapped);
                    IERC20(wrapped).safeTransfer(address(_pm), want);
                    _pm.settle();
                } else {
                    _pm.take(wrapped, address(this), want);
                    IWrappedNative(wrapped).withdraw(want);
                    _settleNative(want);
                }
            } else {
                bool wrapHere = from == wrapped && j != 0 && _kind(keys[j - 1], i) == WRAP;
                want = _outsideSwap(i, key, from, cur, want, false, wrapHere);
                if (wrapHere) {
                    --j;
                    from = NATIVE;
                }
            }
            cur = from;
        }
        return want;
    }

    /// @dev Sells `amount` of `asset`, credited in the pool manager, along its path; returns the native HYPE credited.
    function _sellPath(uint256 i, PoolKey[] memory keys, address asset, uint256 amount) internal returns (uint256) {
        uint256 amt = amount;
        address cur = asset;
        uint256 j = keys.length;
        while (j != 0) {
            --j;
            PoolKey memory key = keys[j];
            uint8 kind = _kind(key, i);
            address to = key.currency0 == cur ? key.currency1 : key.currency0;
            if (amt == 0) revert PartialFill(i);
            if (kind == V4) {
                bool zeroForOne = cur == key.currency0;
                int256 d = _pm.swap(
                    key, SwapParams(zeroForOne, -amt.toInt256(), zeroForOne ? MIN_SQRT_LIMIT : MAX_SQRT_LIMIT), ""
                );
                (int256 inD, int256 outD) = _split(d, zeroForOne);
                if (inD >= 0 || uint256(-inD) != amt || outD < 0) revert PartialFill(i);
                amt = uint256(outD);
            } else if (kind == WRAP) {
                if (cur == wrapped) {
                    _pm.take(wrapped, address(this), amt);
                    IWrappedNative(wrapped).withdraw(amt);
                    _settleNative(amt);
                } else {
                    _pm.take(NATIVE, address(this), amt);
                    IWrappedNative(wrapped).deposit{value: amt}();
                    _pm.sync(wrapped);
                    IERC20(wrapped).safeTransfer(address(_pm), amt);
                    _pm.settle();
                }
            } else {
                amt = _outsideSwap(i, key, cur, to, amt, true, false);
            }
            cur = to;
        }
        return amt;
    }

    /// @dev One swap on a pool of the Uniswap v3 shape, paid by the pool manager and paying into it.
    ///      Exact output (buy): returns what the pool was paid. Exact input (sale): returns what reached the manager.
    function _outsideSwap(
        uint256 i,
        PoolKey memory key,
        address tokenIn,
        address tokenOut,
        uint256 amount,
        bool exactIn,
        bool wrapHere
    ) internal returns (uint256) {
        address pool = key.hooks;
        bool zeroForOne = tokenIn == key.currency0;
        _pm.sync(tokenOut);
        _tstore(POOL_SLOT, uint256(uint160(pool)));
        _tstore(TOKEN_SLOT, uint256(uint160(tokenIn)));
        _tstore(INLINE_SLOT, wrapHere ? 1 : 0);
        _tstore(PAID_SLOT, 0);
        IV3Pool(pool).swap(
            address(_pm),
            zeroForOne,
            exactIn ? amount.toInt256() : -amount.toInt256(),
            zeroForOne ? MIN_SQRT_LIMIT : MAX_SQRT_LIMIT,
            ""
        );
        _tstore(POOL_SLOT, 0);
        _tstore(INLINE_SLOT, 0);
        uint256 paid = _tload(PAID_SLOT);
        uint256 got = _pm.settle();
        if (exactIn) {
            if (paid != amount) revert PartialFill(i);
            return got;
        }
        if (got != amount) revert PartialFill(i);
        return paid;
    }

    // ------------------------------------------------------------------------------------------------------------
    // Checks and helpers
    // ------------------------------------------------------------------------------------------------------------

    /// @dev Checks the shape of asset i's path: from native HYPE, each key holding the currency reached, to the asset.
    function _checkPath(uint256 i, address asset, PoolKey[] calldata keys, bool isBuy) internal view {
        uint256 m = keys.length;
        if (asset == wrapped) {
            if (m != 0) revert BadRoute(i);
            return;
        }
        if (m == 0) {
            if (isBuy) revert BadRoute(i);
            return;
        }
        address cur = NATIVE;
        for (uint256 j; j < m; ++j) {
            PoolKey calldata key = keys[j];
            uint8 kind = _kind(key, i);
            if (kind == OUTSIDE) {
                if (key.currency0 == NATIVE || key.currency0 >= key.currency1) revert BadRoute(i);
            }
            if (cur == key.currency0) cur = key.currency1;
            else if (cur == key.currency1) cur = key.currency0;
            else revert BadRoute(i);
        }
        if (cur != asset) revert BadRoute(i);
    }

    /// @dev Classifies a key of asset i's path; reverts BadRoute(i) for a shape that is none of the three.
    function _kind(PoolKey memory key, uint256 i) internal view returns (uint8) {
        if (key.tickSpacing != 0) return V4;
        if (key.fee != 0) revert BadRoute(i);
        if (key.hooks == address(0)) {
            if (key.currency0 == NATIVE && key.currency1 == wrapped) return WRAP;
            revert BadRoute(i);
        }
        return OUTSIDE;
    }

    function _split(int256 d, bool zeroForOne) internal pure returns (int256 inD, int256 outD) {
        int256 a0 = int256(int128(d >> 128));
        int256 a1 = int256(int128(d));
        return zeroForOne ? (a0, a1) : (a1, a0);
    }

    /// @dev Sends `to` the whole balance of every listed asset not skipped, then all native HYPE gained by the call.
    function _finish(address[] memory list, uint256 skipMask, address to, uint256 base) internal {
        uint256 n = list.length;
        for (uint256 i; i < n; ++i) {
            if (skipMask & (1 << i) != 0) continue;
            uint256 bal = IERC20(list[i]).balanceOf(address(this));
            if (bal != 0) IERC20(list[i]).safeTransfer(to, bal);
        }
        uint256 nat = address(this).balance;
        if (nat > base) {
            (bool ok,) = to.call{value: nat - base}("");
            if (!ok) revert NativeRefused();
        }
    }

    function _checkRecipient(address to) internal view {
        if (to == address(0) || to == address(this) || to == wrapped) revert BadRecipient();
    }

    function _enter() internal {
        if (_tload(LOCK_SLOT) != 0) revert Reentered();
        _tstore(LOCK_SLOT, 1);
    }

    function _exit() internal {
        _tstore(LOCK_SLOT, 0);
    }

    function _tload(bytes32 slot) internal view returns (uint256 v) {
        assembly ("memory-safe") {
            v := tload(slot)
        }
    }

    function _tstore(bytes32 slot, uint256 v) internal {
        assembly ("memory-safe") {
            tstore(slot, v)
        }
    }
}
