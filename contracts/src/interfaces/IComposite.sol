// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

/// @title IComposite
/// @notice A composite is one ERC-20 share that holds a fixed, sorted list of other ERC-20s. Mint it with the tokens
///         inside, redeem it for them. Nobody can change the list, pause it, take a fee or upgrade it.
/// @dev Entry i of every array and bit i of every mask (bit 0 is the lowest) is assets()[i].
interface IComposite {
    event Minted(address indexed minter, address indexed to, uint256 shares, uint256[] amountsIn, uint256[] balances);
    event Redeemed(
        address indexed owner, address indexed to, uint256 shares, uint256 skipMask, uint256[] amountsOut, uint256[] balances
    );
    event Harvested(uint256 mask);

    error NotFactory();
    error NotInitialized();
    error BadMask();
    error BadShares();
    error BadRecipient();
    error BadLength();
    error SupplyCap();
    error OverMax(address asset, uint256 amount, uint256 max);
    error UnderMin(address asset, uint256 amount, uint256 min);
    error NothingOut();
    error UnexpectedNative();

    /// @notice Mint exactly `shares` to `to`, pulling ceil(balance * shares / supply) of every asset from the caller.
    function mint(uint256 shares, address to, uint256[] calldata maxIn) external returns (uint256[] memory amountsIn);

    /// @notice Burn `shares` of the caller and pay `to` floor(balance * shares / supply) of every asset not skipped.
    function redeem(uint256 shares, address to, uint256 skipMask, uint256[] calldata minOut)
        external
        returns (uint256[] memory amountsOut);

    /// @notice Collect the rewards of every claim leg in `mask`, then wrap any native HYPE held.
    function harvest(uint256 mask) external;

    function initialize(
        string calldata name_,
        string calldata symbol_,
        address[] calldata assets_,
        uint256 claimMask_,
        bool wrapsNative_,
        address to
    ) external;

    function assets() external view returns (address[] memory);
    function claimMask() external view returns (uint256);
    function wrapsNative() external view returns (bool);
    function previewMint(uint256 shares) external view returns (uint256[] memory amountsIn);
    function previewRedeem(uint256 shares) external view returns (uint256[] memory amountsOut);
    function factory() external view returns (address);
    function wrapped() external view returns (address);
    function DEAD_SHARES() external view returns (uint256);
    function MAX_SUPPLY() external view returns (uint256);
}
