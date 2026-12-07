// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Test} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {ReentrancyGuardTransient} from "@openzeppelin/contracts/utils/ReentrancyGuardTransient.sol";

import {Composite} from "../src/Composite.sol";
import {CompositeFactory} from "../src/CompositeFactory.sol";
import {IComposite} from "../src/interfaces/IComposite.sol";
import {MockToken, MockWHYPE, MockLaunch} from "./Mocks.sol";

/// @dev A token that calls the receiver after every transfer, like an ERC-777 tokensReceived hook.
contract HookToken is MockToken {
    constructor() MockToken("Hook", "HK", 18) {}

    function _update(address from, address to, uint256 value) internal override {
        super._update(from, to, value);
        if (from != address(0) && to.code.length != 0) {
            (bool ok,) = to.call(abi.encodeWithSignature("onTokenReceived()"));
            ok;
        }
    }
}

/// @dev A receiver that, mid-redeem, reads the composite the way a naive integrator would.
contract Observer {
    Composite public k;
    address public asset;
    uint256 public naivePerShare; // balanceOf(composite) * 1e18 / totalSupply, as seen mid-redeem
    bool public previewReverted;

    function set(Composite k_, address asset_) external {
        k = k_;
        asset = asset_;
    }

    function onTokenReceived() external {
        if (address(k) == address(0) || naivePerShare != 0) return;
        naivePerShare = IERC20(asset).balanceOf(address(k)) * 1e18 / k.totalSupply();
        try k.previewRedeem(1e18) {} catch {
            previewReverted = true;
        }
    }
}

/// @dev A claim leg that, when the composite claims, tries to re-enter it.
contract ReentrantLeg is MockToken {
    address public rewardAsset;
    uint8 public mode; // 1 mint, 2 redeem, 3 harvest, 4 previewRedeem
    address public target;

    constructor(address reward) MockToken("RL", "RL", 18) {
        rewardAsset = reward;
    }

    function arm(address t, uint8 m) external {
        target = t;
        mode = m;
    }

    function claimRewards(address) external returns (uint256) {
        if (mode == 0) return 0;
        uint256[] memory z = new uint256[](IComposite(target).assets().length);
        if (mode == 1) IComposite(target).mint(1, address(this), z);
        if (mode == 2) IComposite(target).redeem(1, address(this), 0, z);
        if (mode == 3) IComposite(target).harvest(0);
        if (mode == 4) IComposite(target).previewRedeem(1);
        return 0;
    }
}

contract ReviewCompositeTest is Test {
    CompositeFactory factory;
    MockWHYPE whype;
    address alice = makeAddr("alice");
    address bob = makeAddr("bob");
    address mallory = makeAddr("mallory");

    function setUp() public virtual {
        whype = new MockWHYPE();
        factory = new CompositeFactory(address(whype));
    }

    function _one(address a) internal pure returns (address[] memory l) {
        l = new address[](1);
        l[0] = a;
    }

    function _u(uint256 x) internal pure returns (uint256[] memory u) {
        u = new uint256[](1);
        u[0] = x;
    }

    /// Info: MIN_UNITS is in base units, not value. A composite seeded at the floor with an 18-decimal token can be
    /// filled to MAX_SUPPLY with 1e6 whole tokens, which the filler keeps (it can redeem later); minting then closes.
    function test_supply_cap_fill_cost_at_the_floor() public {
        MockToken t = new MockToken("Cheap", "CHP", 18);
        t.mint(alice, 1e6);
        vm.startPrank(alice);
        t.approve(address(factory), 1e6);
        Composite k = Composite(payable(factory.create("C", "C", _one(address(t)), _u(1e6), 0)));
        vm.stopPrank();

        uint256 room = k.MAX_SUPPLY() - k.totalSupply();
        uint256 cost = k.previewMint(room)[0];
        assertEq(cost, 1e24 - 1e6, "1e6 whole tokens fill the cap");
        t.mint(mallory, cost);
        vm.startPrank(mallory);
        t.approve(address(k), cost);
        k.mint(room, mallory, _u(cost));
        vm.stopPrank();

        t.mint(bob, 1e18);
        vm.startPrank(bob);
        t.approve(address(k), 1e18);
        vm.expectRevert(IComposite.SupplyCap.selector);
        k.mint(1, bob, _u(1e18));
        vm.stopPrank();

        // the filler gets it all back whenever it likes
        vm.prank(mallory);
        uint256[] memory out = k.redeem(room, mallory, 0, new uint256[](1));
        assertEq(out[0], cost);
    }

    /// Info: mid-redeem, shares are already burnt and assets not yet sent, so a naive balanceOf / totalSupply price
    /// read from a token hook is inflated; previewRedeem correctly reverts under the lock.
    function test_mid_redeem_naive_price_is_inflated_but_preview_reverts() public {
        MockToken b = new MockToken("B", "B", 18);
        HookToken h = new HookToken();
        while (address(h) > address(b)) h = new HookToken(); // the hook token is paid first
        address[] memory l = new address[](2);
        (l[0], l[1]) = (address(h), address(b));
        uint256[] memory u = new uint256[](2);
        u[0] = 1e18;
        u[1] = 1e18;
        h.mint(alice, 1e18);
        b.mint(alice, 1e18);
        vm.startPrank(alice);
        h.approve(address(factory), 1e18);
        b.approve(address(factory), 1e18);
        Composite k = Composite(payable(factory.create("H", "H", l, u, 0)));
        Observer o = new Observer();
        o.set(k, address(b));
        // redeem half the supply to the observer: the hook token is paid first or second; either way
        // the observer reads B mid-call
        k.redeem(5e17, address(o), 0, new uint256[](2));
        vm.stopPrank();
        assertTrue(o.previewReverted(), "previews revert under the lock");
        // fair per-share B is 1e18 before and after; mid-call the naive read is higher whenever B was not yet sent
        assertEq(o.naivePerShare(), 2e18, "naive read doubled mid-redeem (fair: 1e18)");
    }

    /// Design: redeem does not harvest. A holder who exits without harvesting leaves its slice of the waiting
    /// rewards to those who stay (the zap's zapOut does not harvest either).
    function test_redeem_leaves_waiting_rewards_behind() public {
        MockLaunch leg = new MockLaunch(address(0));
        vm.deal(address(leg), 100 ether);
        leg.mint(alice, 1e18);
        vm.deal(alice, 10 ether);
        vm.startPrank(alice);
        whype.deposit{value: 1e18}();
        address[] memory l = new address[](2);
        bool legFirst = address(leg) < address(whype);
        (l[0], l[1]) = legFirst ? (address(leg), address(whype)) : (address(whype), address(leg));
        uint256[] memory u = new uint256[](2);
        u[0] = 1e18;
        u[1] = 1e18;
        leg.approve(address(factory), 1e18);
        whype.approve(address(factory), 1e18);
        Composite k = Composite(payable(factory.create("N", "N", l, u, legFirst ? 1 : 2)));
        vm.stopPrank();

        leg.accrue(address(k), 10 ether); // rewards waiting, not yet harvested
        uint256 wIdx = legFirst ? 1 : 0;
        uint256 before = whype.balanceOf(alice);
        uint256 mine = k.balanceOf(alice);
        vm.prank(alice);
        uint256[] memory out = k.redeem(mine, alice, 0, new uint256[](2));
        assertEq(whype.balanceOf(alice) - before, out[wIdx]);
        assertLt(out[wIdx], 1e18, "the 99.9% holder got none of the 10 HYPE waiting");
        k.harvest(k.claimMask());
        assertEq(whype.balanceOf(address(k)), 1e18 - out[wIdx] + 10 ether, "it all went to the dead shares");
    }

    /// Exit stays open: a leg whose transfer and balanceOf both revert is skipped and never called.
    function test_redeem_with_a_dead_asset_skipped_makes_no_call_to_it() public {
        MockToken a = new MockToken("A", "A", 18);
        MockToken b = new MockToken("B", "B", 18);
        address[] memory l = new address[](2);
        (l[0], l[1]) = address(a) < address(b) ? (address(a), address(b)) : (address(b), address(a));
        uint256[] memory u = new uint256[](2);
        u[0] = 1e18;
        u[1] = 1e18;
        a.mint(alice, 1e18);
        b.mint(alice, 1e18);
        vm.startPrank(alice);
        a.approve(address(factory), 1e18);
        b.approve(address(factory), 1e18);
        Composite k = Composite(payable(factory.create("D", "D", l, u, 0)));
        vm.stopPrank();
        vm.etch(l[0], hex"5f5ffd"); // asset 0 now reverts on every call, even balanceOf
        vm.prank(alice);
        k.redeem(5e17, alice, 1, new uint256[](2));
        vm.expectRevert();
        k.previewRedeem(1);
    }

    /// A composite cannot list itself: the predicted clone has no shares to seed with.
    function test_cannot_list_the_predicted_clone() public {
        address next = factory.nextComposite();
        MockToken a = new MockToken("A", "A", 18);
        address[] memory l = new address[](2);
        (l[0], l[1]) = address(a) < next ? (address(a), next) : (next, address(a));
        uint256[] memory u = new uint256[](2);
        u[0] = 1e6;
        u[1] = 1e6;
        a.mint(alice, 1e6);
        vm.startPrank(alice);
        a.approve(address(factory), 1e6);
        vm.expectRevert();
        factory.create("S", "S", l, u, 0);
        vm.stopPrank();
    }

    /// A claim leg that re-enters during the harvest of a mint is refused, whatever it tries.
    function test_reentrant_claim_leg_is_refused() public {
        MockToken rwd = new MockToken("R", "R", 18);
        ReentrantLeg leg = new ReentrantLeg(address(rwd));
        address[] memory l = new address[](2);
        bool legFirst = address(leg) < address(rwd);
        (l[0], l[1]) = legFirst ? (address(leg), address(rwd)) : (address(rwd), address(leg));
        uint256[] memory u = new uint256[](2);
        u[0] = 1e18;
        u[1] = 1e18;
        leg.mint(alice, 10e18);
        rwd.mint(alice, 10e18);
        vm.startPrank(alice);
        leg.approve(address(factory), 1e18);
        rwd.approve(address(factory), 1e18);
        Composite k = Composite(payable(factory.create("RL", "RL", l, u, legFirst ? 1 : 2)));
        leg.approve(address(k), type(uint256).max);
        rwd.approve(address(k), type(uint256).max);
        vm.stopPrank();
        uint256[] memory mx = new uint256[](2);
        mx[0] = type(uint256).max;
        mx[1] = type(uint256).max;
        for (uint8 m = 1; m <= 4; ++m) {
            leg.arm(address(k), m);
            vm.prank(alice);
            vm.expectRevert(ReentrancyGuardTransient.ReentrancyGuardReentrantCall.selector);
            k.mint(1e18, alice, mx);
        }
        // the exit stays open: redeem never calls the leg's claim
        vm.prank(alice);
        k.redeem(1e17, alice, 0, new uint256[](2));
    }
}
