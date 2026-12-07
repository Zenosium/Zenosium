// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {ICompositeFactory} from "./ICompositeFactory.sol";

/// @title ICompositeFactoryV2
/// @notice CompositeFactory's interface (same create, same CompositeCreated log, same registry), plus the burn that
///         every create makes: burnAmount of burnToken, taken from the creator and destroyed in the same call.
interface ICompositeFactoryV2 is ICompositeFactory {
    /// @notice A create destroyed `amount` of burnToken: burnAmount from `creator`, plus any burnToken that had been
    ///         sent to the factory by mistake (the factory never keeps any).
    event Burned(address indexed creator, address indexed composite, uint256 amount);

    /// @notice The factory did not receive exactly burnAmount from the creator (a taxed or broken transfer).
    error BurnInexact(uint256 received, uint256 expected);
    /// @notice burn() returned but totalSupply did not fall by exactly what was burned, or the factory still holds some.
    error BurnFailed(uint256 supplyDrop, uint256 burned);
    /// @notice The constructor refuses a burn amount of zero.
    error NoBurn();

    /// @notice The token every create burns ($ZENOSIUM on Elysium). Fixed at deployment.
    function burnToken() external view returns (address);
    /// @notice How much of burnToken every create burns, in its base units (10,000e18 on Elysium). Fixed at deployment.
    function burnAmount() external view returns (uint256);
    /// @notice The address the next composite will be cloned at.
    function nextComposite() external view returns (address);
}
