// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IComposite} from "../src/interfaces/IComposite.sol";

contract MockToken is ERC20 {
    uint8 internal immutable _dec;

    constructor(string memory n, string memory s, uint8 d) ERC20(n, s) {
        _dec = d;
    }

    function decimals() public view override returns (uint8) {
        return _dec;
    }

    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }
}

/// @dev Takes 1% of every transfer.
contract FeeToken is MockToken {
    constructor() MockToken("Fee", "FEE", 18) {}

    function _update(address from, address to, uint256 value) internal override {
        if (from != address(0) && to != address(0)) {
            uint256 fee = value / 100;
            super._update(from, address(0xFEE), fee);
            value -= fee;
        }
        super._update(from, to, value);
    }
}

contract MockWHYPE is ERC20 {
    constructor() ERC20("Wrapped HYPE", "WHYPE") {}

    function deposit() external payable {
        _mint(msg.sender, msg.value);
    }

    function withdraw(uint256 amount) external {
        _burn(msg.sender, amount);
        (bool ok,) = msg.sender.call{value: amount}("");
        require(ok, "withdraw");
    }

    receive() external payable {
        _mint(msg.sender, msg.value);
    }
}

/// @dev A launch token that pays its holders in `reward` (or native HYPE when reward is zero) on claim.
contract MockLaunch is MockToken {
    address public rewardAsset;
    mapping(address => uint256) public owed;
    bool public broken;

    constructor(address reward) MockToken("Launch", "LNCH", 18) {
        rewardAsset = reward;
    }

    function accrue(address holder, uint256 amount) external payable {
        owed[holder] += amount;
    }

    function breakIt() external {
        broken = true;
    }

    function claimRewards(address to) external returns (uint256 amount) {
        require(!broken, "claim broken");
        amount = owed[msg.sender];
        owed[msg.sender] = 0;
        if (amount == 0) return 0;
        if (rewardAsset == address(0)) {
            (bool ok,) = to.call{value: amount}("");
            require(ok, "native pay");
        } else {
            IERC20(rewardAsset).transfer(to, amount);
        }
    }

    receive() external payable {}
}

/// @dev A token that calls back into a composite during transferFrom.
contract ReentrantToken is MockToken {
    address public target;
    uint8 public mode; // 1: previewMint, 2: mint, 3: redeem, 4: harvest

    constructor() MockToken("Re", "RE", 18) {}

    function arm(address t, uint8 m) external {
        target = t;
        mode = m;
    }

    function transferFrom(address from, address to, uint256 value) public override returns (bool) {
        if (mode != 0) {
            uint8 m = mode;
            mode = 0;
            uint256[] memory z = new uint256[](IComposite(target).assets().length);
            if (m == 1) IComposite(target).previewMint(1e18);
            if (m == 2) IComposite(target).mint(1, address(this), z);
            if (m == 3) IComposite(target).redeem(1, address(this), 0, z);
            if (m == 4) IComposite(target).harvest(0);
        }
        return super.transferFrom(from, to, value);
    }
}
