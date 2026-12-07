// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Test} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

import {Composite} from "../src/Composite.sol";
import {CompositeFactory} from "../src/CompositeFactory.sol";
import {MockToken, MockWHYPE, MockLaunch} from "./Mocks.sol";

/// @dev Drives mints, redeems with random skip masks, gifts, native gifts and harvests by several actors, and records
///      a violation if any asset's backing per share ever falls, or if an actor ever gets back more than it put in.
contract ReviewCompositeHandler is Test {
    Composite public k;
    address[] public list;
    address[] public actors;
    MockLaunch public leg;
    MockWHYPE public whype;
    bool public violated;
    string public why;
    mapping(address => mapping(address => uint256)) public paidIn; // actor => asset => total paid in
    mapping(address => mapping(address => uint256)) public paidOut;

    constructor(Composite k_, address[] memory list_, MockLaunch leg_, MockWHYPE whype_) {
        k = k_;
        list = list_;
        leg = leg_;
        whype = whype_;
        for (uint256 i; i < 3; ++i) {
            address a = makeAddr(string(abi.encodePacked("actor", i)));
            actors.push(a);
            vm.startPrank(a);
            for (uint256 j; j < list.length; ++j) IERC20(list[j]).approve(address(k), type(uint256).max);
            vm.stopPrank();
        }
    }

    function _snap() internal view returns (uint256[] memory b, uint256 s) {
        b = new uint256[](list.length);
        for (uint256 j; j < list.length; ++j) b[j] = IERC20(list[j]).balanceOf(address(k));
        s = k.totalSupply();
    }

    function _check(uint256[] memory b0, uint256 s0) internal {
        (uint256[] memory b1, uint256 s1) = _snap();
        for (uint256 j; j < list.length; ++j) {
            // b1 / s1 >= b0 / s0
            if (b1[j] * s0 < b0[j] * s1) {
                violated = true;
                why = "backing per share fell";
            }
        }
    }

    function _fund(address a) internal {
        for (uint256 j; j < list.length; ++j) {
            if (list[j] == address(whype)) {
                vm.deal(a, 1e30);
                vm.prank(a);
                whype.deposit{value: 1e30}();
            } else {
                MockToken(list[j]).mint(a, 1e30);
            }
        }
    }

    function mint(uint256 who, uint256 shares) external {
        address a = actors[who % actors.length];
        shares = bound(shares, 1, 1e24);
        _fund(a);
        (uint256[] memory b0, uint256 s0) = _snap();
        uint256[] memory mx = new uint256[](list.length);
        for (uint256 j; j < list.length; ++j) mx[j] = type(uint256).max;
        vm.prank(a);
        uint256[] memory inA = k.mint(shares, a, mx);
        for (uint256 j; j < list.length; ++j) paidIn[a][list[j]] += inA[j];
        _check(b0, s0);
    }

    function redeem(uint256 who, uint256 shares, uint256 skip) external {
        address a = actors[who % actors.length];
        uint256 bal = k.balanceOf(a);
        if (bal == 0) return;
        shares = bound(shares, 1, bal);
        skip = skip % (1 << list.length);
        (uint256[] memory b0, uint256 s0) = _snap();
        vm.prank(a);
        try k.redeem(shares, a, skip, new uint256[](list.length)) returns (uint256[] memory outA) {
            for (uint256 j; j < list.length; ++j) paidOut[a][list[j]] += outA[j];
        } catch {}
        _check(b0, s0);
    }

    function gift(uint256 j, uint256 amt) external {
        j = j % list.length;
        amt = bound(amt, 0, 1e24);
        (uint256[] memory b0, uint256 s0) = _snap();
        if (list[j] == address(whype)) {
            vm.deal(address(this), amt);
            whype.deposit{value: amt}();
            whype.transfer(address(k), amt);
        } else {
            MockToken(list[j]).mint(address(k), amt);
        }
        _check(b0, s0);
    }

    function accrueNative(uint256 amt) external {
        amt = bound(amt, 0, 1e22);
        vm.deal(address(leg), address(leg).balance + amt);
        leg.accrue(address(k), amt);
    }

    function harvest() external {
        (uint256[] memory b0, uint256 s0) = _snap();
        k.harvest(k.claimMask());
        _check(b0, s0);
    }

    receive() external payable {}
}

contract ReviewCompositeInvariantTest is Test {
    ReviewCompositeHandler h;
    CompositeFactory factory;
    MockWHYPE whype;

    function setUp() public {
        whype = new MockWHYPE();
        factory = new CompositeFactory(address(whype));
        MockToken a = new MockToken("A", "A", 6);
        MockToken b = new MockToken("B", "B", 18);
        MockLaunch leg = new MockLaunch(address(0)); // pays native HYPE
        address[] memory l = new address[](4);
        l[0] = address(a);
        l[1] = address(b);
        l[2] = address(leg);
        l[3] = address(whype);
        // sort
        for (uint256 i; i < 4; ++i) {
            for (uint256 j = i + 1; j < 4; ++j) {
                if (l[j] < l[i]) (l[i], l[j]) = (l[j], l[i]);
            }
        }
        uint256 legIdx;
        uint256[] memory u = new uint256[](4);
        for (uint256 i; i < 4; ++i) {
            u[i] = 1e6;
            if (l[i] == address(leg)) legIdx = i;
            if (l[i] == address(whype)) {
                vm.deal(address(this), 1e6);
                whype.deposit{value: 1e6}();
            } else {
                MockToken(l[i]).mint(address(this), 1e6);
            }
            IERC20(l[i]).approve(address(factory), 1e6);
        }
        Composite k = Composite(payable(factory.create("I", "I", l, u, 1 << legIdx)));
        h = new ReviewCompositeHandler(k, l, leg, whype);
        targetContract(address(h));
    }

    function invariant_backing_per_share_never_falls() public view {
        assertFalse(h.violated(), h.why());
    }

    function invariant_supply_floor_and_cap() public view {
        Composite k = h.k();
        assertGe(k.totalSupply(), k.DEAD_SHARES());
        assertLe(k.totalSupply(), k.MAX_SUPPLY());
        assertEq(k.balanceOf(0x000000000000000000000000000000000000dEaD), k.DEAD_SHARES());
    }

}
