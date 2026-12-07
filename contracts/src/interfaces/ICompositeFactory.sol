// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

/// @title ICompositeFactory
/// @notice Checks, seeds, clones and numbers composites, and answers which addresses it made.
interface ICompositeFactory {
    event CompositeCreated(
        address indexed composite,
        address indexed creator,
        uint256 index,
        address[] assets,
        uint256[] balances,
        uint256 claimMask,
        string name,
        string symbol
    );

    error BadLength();
    error BadAssets();
    error BelowFloor(address asset);
    error BadMask();
    error RewardNotHeld(address leg, address reward);
    error NoCode(address account);

    /// @notice Make a composite whose first share (1e18 share-wei) holds units[i] of assets[i], pulled from the caller.
    function create(
        string calldata name,
        string calldata symbol,
        address[] calldata assets,
        uint256[] calldata units,
        uint256 claimMask
    ) external returns (address composite);

    function isComposite(address composite) external view returns (bool);
    function indexOf(address composite) external view returns (uint256);
    function count() external view returns (uint256);
    function compositeAt(uint256 index) external view returns (address);
    function implementation() external view returns (address);
    function wrapped() external view returns (address);
    function MIN_UNITS() external view returns (uint256);
    function MAX_ASSETS() external view returns (uint256);
}
