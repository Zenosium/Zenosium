// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {MockToken} from "./Mocks.sol";

/// @dev The shape of $ZENOSIUM for CompositeFactoryV2: burn(uint256) of the caller's own balance, and no burnFrom.
contract MockBurnToken is MockToken {
    constructor() MockToken("Zenosium", "ZENOSIUM", 18) {}

    function burn(uint256 amount) external {
        _burn(msg.sender, amount);
    }
}

/// @dev A "burn" that only moves the tokens to the dead address: totalSupply does not fall.
contract FakeBurnToken is MockToken {
    constructor() MockToken("Fake", "FAKE", 18) {}

    function burn(uint256 amount) external {
        _transfer(msg.sender, 0x000000000000000000000000000000000000dEaD, amount);
    }
}

/// @dev A burn that destroys only half of what it is asked to (the rest stays with the caller).
contract HalfBurnToken is MockToken {
    constructor() MockToken("Half", "HALF", 18) {}

    function burn(uint256 amount) external {
        _burn(msg.sender, amount / 2);
    }
}

/// @dev Takes 1% of every transfer (so the factory receives less than it asked for); burn is honest.
contract TaxedBurnToken is MockToken {
    constructor() MockToken("Taxed", "TAX", 18) {}

    function burn(uint256 amount) external {
        _burn(msg.sender, amount);
    }

    function _update(address from, address to, uint256 value) internal override {
        if (from != address(0) && to != address(0)) {
            uint256 fee = value / 100;
            super._update(from, address(0xFEE), fee);
            value -= fee;
        }
        super._update(from, to, value);
    }
}

/// @dev A burn token that tries to call back into the factory's create while the factory pulls it.
contract ReentrantBurnToken is MockToken {
    address public target;
    bytes public payload;

    constructor() MockToken("Re", "REB", 18) {}

    function arm(address t, bytes calldata p) external {
        target = t;
        payload = p;
    }

    function burn(uint256 amount) external {
        _burn(msg.sender, amount);
    }

    function transferFrom(address from, address to, uint256 value) public override returns (bool) {
        if (target != address(0)) {
            address t = target;
            target = address(0);
            (bool ok, bytes memory ret) = t.call(payload);
            if (!ok) {
                assembly {
                    revert(add(ret, 32), mload(ret))
                }
            }
        }
        return super.transferFrom(from, to, value);
    }
}
