// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {ReentrancyGuardTransient} from "@openzeppelin/contracts/utils/ReentrancyGuardTransient.sol";
import {ERC20Upgradeable} from "@openzeppelin/contracts-upgradeable/token/ERC20/ERC20Upgradeable.sol";
import {ERC20PermitUpgradeable} from
    "@openzeppelin/contracts-upgradeable/token/ERC20/extensions/ERC20PermitUpgradeable.sol";

import {IComposite} from "./interfaces/IComposite.sol";
import {ILaunchToken, IWrappedNative} from "./interfaces/IExternal.sol";
import {Exact} from "./libraries/Exact.sol";

/// @title Composite
/// @notice One ERC-20 share holding a fixed, sorted list of other ERC-20s. Mint with the tokens inside, redeem for
///         them, at exactly what a share holds. No owner, no pause, no fee, no upgrade. Every composite is an EIP-1167
///         clone of this implementation, made and seeded by CompositeFactory.
/// @dev Rounding always favours those who stay: amounts in round up, amounts out round down.
contract Composite is ERC20PermitUpgradeable, ReentrancyGuardTransient, IComposite {
    using SafeERC20 for IERC20;

    /// @notice Share-wei minted to the dead address at creation, so the supply can never return to zero.
    uint256 public constant DEAD_SHARES = 1e15;
    /// @notice The most share-wei that may exist.
    uint256 public constant MAX_SUPPLY = 1e36;
    address internal constant DEAD = 0x000000000000000000000000000000000000dEaD;

    /// @notice The factory that deployed this implementation, and the one caller of initialize.
    address public immutable factory;
    /// @notice The wrapped native token (WHYPE).
    address public immutable wrapped;

    address[] internal _assets;
    /// @notice The assets flagged at creation as launch tokens whose holder rewards this composite claims.
    uint256 public claimMask;
    /// @notice True when a claim leg pays native HYPE, which this composite then wraps.
    bool public wrapsNative;

    constructor(address wrapped_) {
        factory = msg.sender;
        wrapped = wrapped_;
        _disableInitializers();
    }

    /// @inheritdoc IComposite
    function initialize(
        string calldata name_,
        string calldata symbol_,
        address[] calldata assets_,
        uint256 claimMask_,
        bool wrapsNative_,
        address to
    ) external initializer {
        if (msg.sender != factory) revert NotFactory();
        __ERC20_init(name_, symbol_);
        __ERC20Permit_init(name_);
        _assets = assets_;
        claimMask = claimMask_;
        wrapsNative = wrapsNative_;
        _mint(DEAD, DEAD_SHARES);
        _mint(to, 1e18 - DEAD_SHARES);
    }

    // ------------------------------------------------------------------------------------------------------------
    // Operations
    // ------------------------------------------------------------------------------------------------------------

    /// @inheritdoc IComposite
    function mint(uint256 shares, address to, uint256[] calldata maxIn)
        external
        nonReentrant
        returns (uint256[] memory amountsIn)
    {
        address[] memory list = _assets;
        uint256 n = list.length;
        if (shares == 0) revert BadShares();
        if (maxIn.length != n) revert BadLength();
        uint256 supply = totalSupply();
        if (supply == 0) revert NotInitialized();

        _harvest(claimMask);
        if (shares > MAX_SUPPLY - supply) revert SupplyCap();

        uint256[] memory before = new uint256[](n);
        amountsIn = new uint256[](n);
        for (uint256 i; i < n; ++i) {
            uint256 b = IERC20(list[i]).balanceOf(address(this));
            before[i] = b;
            uint256 a = Math.mulDiv(b, shares, supply, Math.Rounding.Ceil);
            if (a > maxIn[i]) revert OverMax(list[i], a, maxIn[i]);
            amountsIn[i] = a;
        }

        uint256[] memory balances = Exact.pull(list, amountsIn, before, msg.sender, address(this));
        _mint(to, shares);
        emit Minted(msg.sender, to, shares, amountsIn, balances);
    }

    /// @inheritdoc IComposite
    function redeem(uint256 shares, address to, uint256 skipMask, uint256[] calldata minOut)
        external
        nonReentrant
        returns (uint256[] memory amountsOut)
    {
        address[] memory list = _assets;
        uint256 n = list.length;
        if (shares == 0) revert BadShares();
        if (to == address(0) || to == address(this)) revert BadRecipient();
        if (skipMask >> n != 0) revert BadMask();
        if (minOut.length != n) revert BadLength();
        uint256 supply = totalSupply();
        if (supply == 0) revert NotInitialized();

        uint256[] memory before = new uint256[](n);
        uint256[] memory owed = new uint256[](n);
        for (uint256 i; i < n; ++i) {
            if (skipMask & (1 << i) != 0) {
                if (minOut[i] != 0) revert UnderMin(list[i], 0, minOut[i]);
                continue;
            }
            uint256 b = IERC20(list[i]).balanceOf(address(this));
            before[i] = b;
            owed[i] = Math.mulDiv(b, shares, supply);
        }

        _burn(msg.sender, shares);

        for (uint256 i; i < n; ++i) {
            if (owed[i] != 0) IERC20(list[i]).safeTransfer(to, owed[i]);
        }

        amountsOut = new uint256[](n);
        uint256[] memory balances = new uint256[](n);
        bool any;
        for (uint256 i; i < n; ++i) {
            if (skipMask & (1 << i) != 0) continue;
            uint256 b = IERC20(list[i]).balanceOf(address(this));
            uint256 debit = b < before[i] ? before[i] - b : 0;
            if (debit > owed[i]) revert Exact.Inexact(list[i]);
            if (debit < minOut[i]) revert UnderMin(list[i], debit, minOut[i]);
            if (debit != 0) any = true;
            amountsOut[i] = debit;
            balances[i] = b;
        }
        if (!any) revert NothingOut();
        emit Redeemed(msg.sender, to, shares, skipMask, amountsOut, balances);
    }

    /// @inheritdoc IComposite
    function harvest(uint256 mask) external nonReentrant {
        if (totalSupply() == 0) revert NotInitialized();
        if (mask & ~claimMask != 0) revert BadMask();
        _harvest(mask);
    }

    /// @notice Accepts native HYPE only in a composite one of whose claim legs pays native HYPE.
    receive() external payable {
        if (!wrapsNative) revert UnexpectedNative();
    }

    // ------------------------------------------------------------------------------------------------------------
    // Views
    // ------------------------------------------------------------------------------------------------------------

    /// @inheritdoc IComposite
    function assets() external view returns (address[] memory) {
        return _assets;
    }

    /// @inheritdoc IComposite
    function previewMint(uint256 shares) external view returns (uint256[] memory amountsIn) {
        return _preview(shares, Math.Rounding.Ceil);
    }

    /// @inheritdoc IComposite
    function previewRedeem(uint256 shares) external view returns (uint256[] memory amountsOut) {
        return _preview(shares, Math.Rounding.Floor);
    }

    // ------------------------------------------------------------------------------------------------------------
    // Internal
    // ------------------------------------------------------------------------------------------------------------

    function _preview(uint256 shares, Math.Rounding rounding) internal view returns (uint256[] memory out) {
        if (_reentrancyGuardEntered()) revert ReentrancyGuardReentrantCall();
        uint256 supply = totalSupply();
        if (supply == 0) revert NotInitialized();
        uint256 n = _assets.length;
        out = new uint256[](n);
        if (shares == 0) return out;
        for (uint256 i; i < n; ++i) {
            address a = _assets[i];
            out[i] = Math.mulDiv(IERC20(a).balanceOf(address(this)), shares, supply, rounding);
        }
    }

    /// @dev Claims every leg in `mask` in rising order (a failing claim reverts the caller), then wraps native held.
    ///      Emits Harvested whenever it does anything, including the harvest inside a mint.
    function _harvest(uint256 mask) internal {
        bool wraps = wrapsNative;
        if (mask == 0 && !wraps) return;
        if (mask != 0) {
            uint256 n = _assets.length;
            for (uint256 i; i < n; ++i) {
                if (mask & (1 << i) != 0) ILaunchToken(_assets[i]).claimRewards(address(this));
            }
        }
        if (wraps) {
            uint256 bal = address(this).balance;
            if (bal != 0) IWrappedNative(wrapped).deposit{value: bal}();
        }
        emit Harvested(mask);
    }
}
