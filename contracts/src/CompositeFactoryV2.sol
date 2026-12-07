// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Clones} from "@openzeppelin/contracts/proxy/Clones.sol";
import {ReentrancyGuardTransient} from "@openzeppelin/contracts/utils/ReentrancyGuardTransient.sol";

import {Composite} from "./Composite.sol";
import {IBurnable} from "./interfaces/IBurnable.sol";
import {IComposite} from "./interfaces/IComposite.sol";
import {ICompositeFactory} from "./interfaces/ICompositeFactory.sol";
import {ICompositeFactoryV2} from "./interfaces/ICompositeFactoryV2.sol";
import {ILaunchToken} from "./interfaces/IExternal.sol";
import {Exact} from "./libraries/Exact.sol";

/// @title CompositeFactoryV2
/// @notice Makes composites exactly as CompositeFactory does (same recipe checks, same clone, same seeding, same
///         CompositeCreated log, same registry views), and every create also burns burnAmount of burnToken
///         ($ZENOSIUM): the factory takes it from the creator with transferFrom and destroys it with the token's own
///         burn(), in the same call. It has no owner, no setting and no fee: nobody receives anything, and the factory
///         keeps nothing (any burnToken sent to it by mistake goes into the next burn).
/// @dev Composite.initialize accepts only the factory that deployed the implementation, so this factory deploys its
///      own Composite implementation (the same, unchanged Composite source). CompositeZap checks no factory: it works
///      with composites of either factory.
///
///      Order inside create: recipe checks, then the burn, then the clone and its seeding. The burn runs before any
///      caller-chosen token is moved, so the one fixed, known token settles first and a creator short of burnToken (or
///      of its allowance) fails at the first transfer, before paying gas for the clone. Everything is one transaction:
///      if the clone or its seeding fails, the burn is undone with it.
contract CompositeFactoryV2 is ICompositeFactoryV2, ReentrancyGuardTransient {
    using SafeERC20 for IERC20;

    /// @notice The least base units of each asset in the first share.
    uint256 public constant MIN_UNITS = 1e6;
    /// @notice The most assets a composite may list, reward assets included.
    uint256 public constant MAX_ASSETS = 16;

    /// @notice The Composite every composite of this factory clones (deployed by this factory, so it answers to it).
    address public immutable implementation;
    /// @notice The wrapped native token, handed to the implementation.
    address public immutable wrapped;
    /// @inheritdoc ICompositeFactoryV2
    address public immutable burnToken;
    /// @inheritdoc ICompositeFactoryV2
    uint256 public immutable burnAmount;

    /// @notice Composites made so far: the last composite's number, and its clone's salt.
    uint256 public count;
    /// @notice n for the n-th composite this factory made, zero for anything else.
    mapping(address => uint256) public indexOf;
    mapping(uint256 => address) internal _byIndex;

    constructor(address wrapped_, address burnToken_, uint256 burnAmount_) {
        if (wrapped_.code.length == 0) revert NoCode(wrapped_);
        if (burnToken_.code.length == 0) revert NoCode(burnToken_);
        if (burnAmount_ == 0) revert NoBurn();
        wrapped = wrapped_;
        burnToken = burnToken_;
        burnAmount = burnAmount_;
        implementation = address(new Composite(wrapped_));
    }

    /// @inheritdoc ICompositeFactory
    /// @dev Also pulls burnAmount of burnToken from the caller (approve this factory for it) and burns it. When
    ///      burnToken is itself one of `assets`, approve burnAmount plus that asset's units.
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

        uint256 burned = _burn(msg.sender);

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
        emit Burned(msg.sender, composite, burned);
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

    /// @inheritdoc ICompositeFactoryV2
    function nextComposite() external view returns (address) {
        return Clones.predictDeterministicAddress(implementation, bytes32(count + 1));
    }

    /// @dev Takes exactly burnAmount from `from`, then burns everything the factory holds of burnToken, and requires
    ///      totalSupply to have fallen by exactly that and the factory to hold none afterwards.
    function _burn(address from) private returns (uint256 burned) {
        IERC20 token = IERC20(burnToken);
        uint256 amount = burnAmount;
        uint256 held = token.balanceOf(address(this));
        token.safeTransferFrom(from, address(this), amount);
        uint256 now_ = token.balanceOf(address(this));
        if (now_ < held || now_ - held != amount) revert BurnInexact(now_ < held ? 0 : now_ - held, amount);

        burned = now_;
        uint256 supply = token.totalSupply();
        IBurnable(address(token)).burn(burned);
        uint256 supplyAfter = token.totalSupply();
        uint256 drop = supplyAfter <= supply ? supply - supplyAfter : 0;
        if (drop != burned || token.balanceOf(address(this)) != 0) revert BurnFailed(drop, burned);
    }

    function _listed(address[] calldata assets, address a) private pure returns (bool) {
        for (uint256 i; i < assets.length; ++i) {
            if (assets[i] == a) return true;
        }
        return false;
    }
}
