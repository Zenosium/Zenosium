// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";

/// @title Exact
/// @notice The balance rule: pull every non-zero amount, then require every balance to have risen by exactly that.
library Exact {
    using SafeERC20 for IERC20;

    error Inexact(address asset);

    /// @param before The receiver's balance of each asset, read before the pull.
    /// @return after_ The receiver's balance of each asset after the pull.
    function pull(address[] memory assets, uint256[] memory amounts, uint256[] memory before, address from, address to)
        internal
        returns (uint256[] memory after_)
    {
        uint256 n = assets.length;
        for (uint256 i; i < n; ++i) {
            if (amounts[i] != 0) IERC20(assets[i]).safeTransferFrom(from, to, amounts[i]);
        }
        after_ = new uint256[](n);
        for (uint256 i; i < n; ++i) {
            uint256 b = IERC20(assets[i]).balanceOf(to);
            if (b < before[i] || b - before[i] != amounts[i]) revert Inexact(assets[i]);
            after_[i] = b;
        }
    }
}
