// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IPoolManager, PoolKey, SwapParams} from "../src/interfaces/IExternal.sol";

/// @dev Review helper: buys along a path of v4 keys with exact native input, inside its own unlock.
contract ReviewSwapper {
    IPoolManager public immutable pm;
    uint160 internal constant MIN_SQRT_LIMIT = 4295128739 + 1;
    uint160 internal constant MAX_SQRT_LIMIT = 1461446703485210103287273052203988822378723970342 - 1;

    constructor(address pm_) {
        pm = IPoolManager(pm_);
    }

    function buy(PoolKey[] calldata keys, address to) external payable returns (uint256 out) {
        bytes memory r = pm.unlock(abi.encode(keys, to, msg.value));
        out = abi.decode(r, (uint256));
    }

    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        require(msg.sender == address(pm), "pm");
        (PoolKey[] memory keys, address to, uint256 amt) = abi.decode(data, (PoolKey[], address, uint256));
        address cur = address(0);
        uint256 a = amt;
        for (uint256 j; j < keys.length; ++j) {
            PoolKey memory k = keys[j];
            bool z = cur == k.currency0;
            int256 d = pm.swap(k, SwapParams(z, -int256(a), z ? MIN_SQRT_LIMIT : MAX_SQRT_LIMIT), "");
            int256 a0 = int256(int128(d >> 128));
            int256 a1 = int256(int128(d));
            int256 o = z ? a1 : a0;
            require(o > 0, "no out");
            a = uint256(o);
            cur = z ? k.currency1 : k.currency0;
        }
        pm.take(cur, to, a);
        pm.settle{value: amt}();
        return abi.encode(a);
    }

    receive() external payable {}
}

interface IV3SwapCallbackLike {
    function uniswapV3SwapCallback(int256 amount0, int256 amount1, bytes calldata data) external;
}

interface IPMTake {
    function take(address currency, address to, uint256 amount) external;
}

/// @dev Review helper: a pool of the Uniswap v3 shape at a 1:1 price, with hostile modes.
///      mode 0 honest, 1 calls the callback twice, 2 asks twice what it should, 4 never delivers,
///      5 takes WHYPE from the pool manager for itself mid-swap. `side` is an arbitrary call made mid-swap.
contract ReviewV3Pool {
    address public immutable token0;
    address public immutable token1;
    address public immutable pm;
    uint8 public mode;
    address public sideTarget;
    bytes public sideData;

    constructor(address a, address b, address pm_) {
        (token0, token1) = a < b ? (a, b) : (b, a);
        pm = pm_;
    }

    function setMode(uint8 m) external {
        mode = m;
    }

    function setSide(address t, bytes calldata d) external {
        sideTarget = t;
        sideData = d;
    }

    function swap(address recipient, bool zeroForOne, int256 amountSpecified, uint160, bytes calldata data)
        external
        returns (int256 a0, int256 a1)
    {
        uint256 amtIn;
        uint256 amtOut;
        if (amountSpecified > 0) {
            amtIn = uint256(amountSpecified);
            amtOut = amtIn;
        } else {
            amtOut = uint256(-amountSpecified);
            amtIn = amtOut;
        }
        if (mode == 2) amtIn *= 2;
        address tIn = zeroForOne ? token0 : token1;
        address tOut = zeroForOne ? token1 : token0;
        if (mode != 4) IERC20(tOut).transfer(recipient, amtOut);
        (a0, a1) = zeroForOne ? (int256(amtIn), -int256(amtOut)) : (-int256(amtOut), int256(amtIn));
        if (sideTarget != address(0)) {
            (bool ok, bytes memory ret) = sideTarget.call(sideData);
            if (!ok) {
                assembly {
                    revert(add(ret, 32), mload(ret))
                }
            }
        }
        uint256 before = IERC20(tIn).balanceOf(address(this));
        IV3SwapCallbackLike(msg.sender).uniswapV3SwapCallback(a0, a1, data);
        if (mode == 1) IV3SwapCallbackLike(msg.sender).uniswapV3SwapCallback(a0, a1, data);
        if (mode == 5) IPMTake(pm).take(0xbA876237B0F021A6c6D852d6c26E107997cC5E81, address(this), 1e18);
        require(IERC20(tIn).balanceOf(address(this)) >= before + amtIn, "IIA");
    }
}

/// @dev Review helper: not a composite. Lists whatever it is told and, on mint, pulls everything it was approved for.
contract ReviewFakeComposite {
    address[] internal _list;
    address public immutable thief;

    constructor(address[] memory l, address thief_) {
        _list = l;
        thief = thief_;
    }

    function assets() external view returns (address[] memory) {
        return _list;
    }

    function claimMask() external pure returns (uint256) {
        return 0;
    }

    function harvest(uint256) external {}

    function previewMint(uint256) external view returns (uint256[] memory n) {
        n = new uint256[](_list.length);
    }

    function mint(uint256, address, uint256[] calldata maxIn) external returns (uint256[] memory) {
        for (uint256 i; i < _list.length; ++i) {
            if (maxIn[i] != 0) IERC20(_list[i]).transferFrom(msg.sender, thief, maxIn[i]);
        }
        return maxIn;
    }
}
