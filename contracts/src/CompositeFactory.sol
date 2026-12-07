// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Clones} from "@openzeppelin/contracts/proxy/Clones.sol";
import {ReentrancyGuardTransient} from "@openzeppelin/contracts/utils/ReentrancyGuardTransient.sol";

import {Composite} from "./Composite.sol";
import {IComposite} from "./interfaces/IComposite.sol";
import {ICompositeFactory} from "./interfaces/ICompositeFactory.sol";
import {ILaunchToken} from "./interfaces/IExternal.sol";
import {Exact} from "./libraries/Exact.sol";

/// @title CompositeFactory
/// @notice Makes composites. Anyone may call create; the factory checks the recipe, clones the implementation at an
///         address the caller cannot choose, seeds it with the caller's tokens and initialises it, all in one call,
///         so a composite is never observable empty. It has no owner and no setting, and charges nothing.
contract CompositeFactory is ICompositeFactory, ReentrancyGuardTransient {
    /// @notice The least base units of each asset in the first share.
    uint256 public constant MIN_UNITS = 1e6;
    /// @notice The most assets a composite may list, reward assets included.
    uint256 public constant MAX_ASSETS = 16;

    /// @notice The Composite every composite of this factory clones.
    address public immutable implementation;
    /// @notice The wrapped native token, handed to the implementation.
    address public immutable wrapped;

    /// @notice Composites made so far: the last composite's number, and its clone's salt.
    uint256 public count;
    /// @notice n for the n-th composite this factory made, zero for anything else.
    mapping(address => uint256) public indexOf;
    mapping(uint256 => address) internal _byIndex;

    constructor(address wrapped_) {
        if (wrapped_.code.length == 0) revert NoCode(wrapped_);
        wrapped = wrapped_;
        implementation = address(new Composite(wrapped_));
    }

    /// @inheritdoc ICompositeFactory
    function create(
        string calldata name,
        string calldata symbol,
        address[] calldata assets,
        uint256[] calldata units,
        uint256 claimMask
    ) external nonReentrant returns (address composite) {
        uint256 n = assets.length;
        if (n != units.length) revert BadLength();
        if (n == 0 || n > MAX_ASSETS) revert BadAssets();
        address prev;
        for (uint256 i; i < n; ++i) {
            if (assets[i] <= prev) revert BadAssets();
            prev = assets[i];
        }
        for (uint256 i; i < n; ++i) {
            if (units[i] < MIN_UNITS) revert BelowFloor(assets[i]);
        }
        if (claimMask >> n != 0) revert BadMask();

        bool wrapsNative;
        for (uint256 i; i < n; ++i) {
            if (claimMask & (1 << i) == 0) continue;
            address reward = ILaunchToken(assets[i]).rewardAsset();
            if (reward == address(0)) {
                reward = wrapped;
                wrapsNative = true;
            }
            if (!_listed(assets, reward)) revert RewardNotHeld(assets[i], reward);
        }

        uint256 index = ++count;
        composite = Clones.cloneDeterministic(implementation, bytes32(index));

        address[] memory list = assets;
        uint256[] memory amounts = units;
        uint256[] memory before = new uint256[](n);
        for (uint256 i; i < n; ++i) {
            before[i] = IERC20(list[i]).balanceOf(composite);
        }
        uint256[] memory balances = Exact.pull(list, amounts, before, msg.sender, composite);

        indexOf[composite] = index;
        _byIndex[index] = composite;
        emit CompositeCreated(composite, msg.sender, index, list, balances, claimMask, name, symbol);
        IComposite(composite).initialize(name, symbol, assets, claimMask, wrapsNative, msg.sender);
    }

    /// @inheritdoc ICompositeFactory
    function isComposite(address composite) external view returns (bool) {
        return indexOf[composite] != 0;
    }

    /// @inheritdoc ICompositeFactory
    function compositeAt(uint256 index) external view returns (address) {
        return _byIndex[index];
    }

    /// @notice The address the next composite will be cloned at.
    function nextComposite() external view returns (address) {
        return Clones.predictDeterministicAddress(implementation, bytes32(count + 1));
    }

    function _listed(address[] calldata assets, address a) private pure returns (bool) {
        for (uint256 i; i < assets.length; ++i) {
            if (assets[i] == a) return true;
        }
        return false;
    }
}
