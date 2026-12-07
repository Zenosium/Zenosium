// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

/// @notice A token whose holder can destroy its own balance (the shape $ZENOSIUM's implementation declares; it has no
///         burnFrom, so CompositeFactoryV2 takes the tokens first and burns its own).
interface IBurnable {
    /// @notice Destroys `amount` of the caller's tokens, lowering totalSupply by as much.
    function burn(uint256 amount) external;
}
