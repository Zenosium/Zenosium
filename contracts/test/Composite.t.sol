// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Test} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {ERC20PermitUpgradeable} from
    "@openzeppelin/contracts-upgradeable/token/ERC20/extensions/ERC20PermitUpgradeable.sol";
import {Initializable} from "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";
import {ReentrancyGuardTransient} from "@openzeppelin/contracts/utils/ReentrancyGuardTransient.sol";

import {Composite} from "../src/Composite.sol";
import {CompositeFactory} from "../src/CompositeFactory.sol";
import {IComposite} from "../src/interfaces/IComposite.sol";
import {ICompositeFactory} from "../src/interfaces/ICompositeFactory.sol";
import {Exact} from "../src/libraries/Exact.sol";
import {MockToken, FeeToken, MockWHYPE, MockLaunch, ReentrantToken} from "./Mocks.sol";

contract CompositeTest is Test {
    CompositeFactory factory;
    MockWHYPE whype;
    MockToken aaa; // 8 decimals
    MockToken bbb; // 18 decimals
    address alice = makeAddr("alice");
    address bob = makeAddr("bob");
    address constant DEAD = 0x000000000000000000000000000000000000dEaD;

    function setUp() public virtual {
        whype = new MockWHYPE();
        factory = new CompositeFactory(address(whype));
        bbb = new MockToken("Beta", "BBB", 18);
        aaa = new MockToken("Alpha", "AAA", 8);
        while (address(aaa) > address(bbb)) aaa = new MockToken("Alpha", "AAA", 8);
        for (uint256 i; i < 2; ++i) {
            address u = i == 0 ? alice : bob;
            aaa.mint(u, 1_000_000e8);
            bbb.mint(u, 1_000_000e18);
            vm.startPrank(u);
            aaa.approve(address(factory), type(uint256).max);
            bbb.approve(address(factory), type(uint256).max);
            vm.stopPrank();
        }
    }

    function _two() internal view returns (address[] memory a) {
        a = new address[](2);
        a[0] = address(aaa);
        a[1] = address(bbb);
    }

    function _units(uint256 x, uint256 y) internal pure returns (uint256[] memory u) {
        u = new uint256[](2);
        u[0] = x;
        u[1] = y;
    }

    function _make() internal returns (Composite k) {
        vm.prank(alice);
        k = Composite(payable(factory.create("Two", "TWO", _two(), _units(2e8, 50e18), 0)));
        vm.startPrank(alice);
        aaa.approve(address(k), type(uint256).max);
        bbb.approve(address(k), type(uint256).max);
        vm.stopPrank();
        vm.startPrank(bob);
        aaa.approve(address(k), type(uint256).max);
        bbb.approve(address(k), type(uint256).max);
        vm.stopPrank();
    }

    function _max() internal pure returns (uint256[] memory m) {
        m = new uint256[](2);
        m[0] = type(uint256).max;
        m[1] = type(uint256).max;
    }

    // ----------------------------------------------------------------------------------------------------------
    // Creation
    // ----------------------------------------------------------------------------------------------------------

    function test_create_seeds_and_numbers() public {
        address predicted = factory.nextComposite();
        Composite k = _make();
        assertEq(address(k), predicted);
        assertEq(factory.count(), 1);
        assertEq(factory.indexOf(address(k)), 1);
        assertEq(factory.compositeAt(1), address(k));
        assertTrue(factory.isComposite(address(k)));
        assertFalse(factory.isComposite(address(0x1234)));
        assertEq(k.totalSupply(), 1e18);
        assertEq(k.balanceOf(DEAD), 1e15);
        assertEq(k.balanceOf(alice), 1e18 - 1e15);
        assertEq(aaa.balanceOf(address(k)), 2e8);
        assertEq(bbb.balanceOf(address(k)), 50e18);
        assertEq(k.name(), "Two");
        assertEq(k.symbol(), "TWO");
        assertEq(k.decimals(), 18);
        assertEq(k.factory(), address(factory));
        assertEq(k.wrapped(), address(whype));
        address[] memory a = k.assets();
        assertEq(a.length, 2);
        assertEq(a[0], address(aaa));
        assertEq(k.claimMask(), 0);
        assertFalse(k.wrapsNative());
    }

    function test_create_counts_what_already_sat_at_the_address() public {
        address predicted = factory.nextComposite();
        aaa.mint(predicted, 7);
        Composite k = _make();
        assertEq(aaa.balanceOf(address(k)), 2e8 + 7);
    }

    function test_create_checks() public {
        address[] memory a = _two();
        vm.startPrank(alice);
        vm.expectRevert(ICompositeFactory.BadLength.selector);
        factory.create("x", "x", a, new uint256[](1), 0);

        vm.expectRevert(ICompositeFactory.BadAssets.selector);
        factory.create("x", "x", new address[](0), new uint256[](0), 0);

        address[] memory rev = new address[](2);
        rev[0] = address(bbb);
        rev[1] = address(aaa);
        vm.expectRevert(ICompositeFactory.BadAssets.selector);
        factory.create("x", "x", rev, _units(1e6, 1e6), 0);

        address[] memory dup = new address[](2);
        dup[0] = address(aaa);
        dup[1] = address(aaa);
        vm.expectRevert(ICompositeFactory.BadAssets.selector);
        factory.create("x", "x", dup, _units(1e6, 1e6), 0);

        address[] memory zero = new address[](1);
        vm.expectRevert(ICompositeFactory.BadAssets.selector);
        factory.create("x", "x", zero, new uint256[](1), 0);

        address[] memory many = new address[](17);
        for (uint256 i; i < 17; ++i) many[i] = address(uint160(i + 1));
        vm.expectRevert(ICompositeFactory.BadAssets.selector);
        factory.create("x", "x", many, new uint256[](17), 0);

        vm.expectRevert(abi.encodeWithSelector(ICompositeFactory.BelowFloor.selector, address(bbb)));
        factory.create("x", "x", a, _units(1e6, 1e6 - 1), 0);

        vm.expectRevert(ICompositeFactory.BadMask.selector);
        factory.create("x", "x", a, _units(1e6, 1e6), 4);
        vm.stopPrank();
    }

    function test_create_refuses_a_non_token_and_a_taxed_token() public {
        FeeToken fee = new FeeToken();
        fee.mint(alice, 1e24);
        vm.prank(alice);
        fee.approve(address(factory), type(uint256).max);
        address[] memory a = new address[](1);
        a[0] = address(fee);
        uint256[] memory u = new uint256[](1);
        u[0] = 1e18;
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(Exact.Inexact.selector, address(fee)));
        factory.create("x", "x", a, u, 0);

        a[0] = address(0xBEEF); // no code
        vm.prank(alice);
        vm.expectRevert();
        factory.create("x", "x", a, u, 0);
    }

    function test_initialize_is_the_factory_alone_and_once() public {
        Composite k = _make();
        vm.expectRevert(Initializable.InvalidInitialization.selector);
        vm.prank(address(factory));
        k.initialize("a", "b", _two(), 0, false, alice);

        Composite impl = Composite(payable(factory.implementation()));
        vm.expectRevert(Initializable.InvalidInitialization.selector);
        impl.initialize("a", "b", _two(), 0, false, alice);
        vm.expectRevert(IComposite.NotInitialized.selector);
        impl.previewMint(1);
    }

    // ----------------------------------------------------------------------------------------------------------
    // The worked example in kind (8 and 18 decimals)
    // ----------------------------------------------------------------------------------------------------------

    function test_worked_example() public {
        Composite k = _make();

        vm.prank(bob);
        uint256[] memory inA = k.mint(10e18, bob, _max());
        assertEq(inA[0], 20e8);
        assertEq(inA[1], 500e18);
        assertEq(k.totalSupply(), 11e18);

        vm.prank(bob);
        uint256[] memory outA = k.redeem(4e18, bob, 0, new uint256[](2));
        assertEq(outA[0], 8e8);
        assertEq(outA[1], 200e18);
        assertEq(k.totalSupply(), 7e18);
        assertEq(aaa.balanceOf(address(k)), 14e8);
        assertEq(bbb.balanceOf(address(k)), 350e18);

        aaa.mint(address(k), 1); // a gift of one base unit
        vm.prank(bob);
        uint256[] memory inB = k.mint(1e18, bob, _max());
        assertEq(inB[0], 200_000_001); // ceil(1,400,000,001 / 7)
        assertEq(aaa.balanceOf(address(k)), 1_600_000_002);

        vm.prank(bob);
        uint256[] memory outB = k.redeem(1e18, bob, 0, new uint256[](2));
        assertEq(outB[0], 200_000_000); // floor(1,600,000,002 / 8)
        assertEq(aaa.balanceOf(address(k)), 1_400_000_002);
    }

    // ----------------------------------------------------------------------------------------------------------
    // Mint
    // ----------------------------------------------------------------------------------------------------------

    function test_mint_checks() public {
        Composite k = _make();
        vm.startPrank(bob);
        vm.expectRevert(IComposite.BadShares.selector);
        k.mint(0, bob, _max());
        vm.expectRevert(IComposite.BadLength.selector);
        k.mint(1, bob, new uint256[](1));
        uint256[] memory m = _max();
        m[1] = 50e18 - 1;
        vm.expectRevert(abi.encodeWithSelector(IComposite.OverMax.selector, address(bbb), 50e18, 50e18 - 1));
        k.mint(1e18, bob, m);
        vm.expectRevert();
        k.mint(1e18, address(0), _max());
        vm.stopPrank();
    }

    function test_mint_supply_cap() public {
        Composite k = _make();
        // supply 1e18; the cap is 1e36
        aaa.mint(bob, type(uint128).max);
        bbb.mint(bob, type(uint192).max);
        vm.prank(bob);
        vm.expectRevert(IComposite.SupplyCap.selector);
        k.mint(1e36, bob, _max());
    }

    function test_mint_rounds_up_by_under_one_unit() public {
        Composite k = _make();
        vm.prank(bob);
        uint256[] memory a = k.mint(1, bob, _max()); // one share-wei
        assertEq(a[0], 1); // ceil(2e8 * 1 / 1e18) = 1
        assertEq(a[1], 50); // 50e18 / 1e18 = 50 exactly
    }

    // ----------------------------------------------------------------------------------------------------------
    // Redeem
    // ----------------------------------------------------------------------------------------------------------

    function test_redeem_checks() public {
        Composite k = _make();
        vm.startPrank(alice);
        vm.expectRevert(IComposite.BadShares.selector);
        k.redeem(0, alice, 0, new uint256[](2));
        vm.expectRevert(IComposite.BadRecipient.selector);
        k.redeem(1e17, address(0), 0, new uint256[](2));
        vm.expectRevert(IComposite.BadRecipient.selector);
        k.redeem(1e17, address(k), 0, new uint256[](2));
        vm.expectRevert(IComposite.BadMask.selector);
        k.redeem(1e17, alice, 4, new uint256[](2));
        vm.expectRevert(IComposite.BadLength.selector);
        k.redeem(1e17, alice, 0, new uint256[](3));
        uint256[] memory mo = new uint256[](2);
        mo[0] = 1;
        vm.expectRevert(abi.encodeWithSelector(IComposite.UnderMin.selector, address(aaa), 0, 1));
        k.redeem(1e17, alice, 1, mo);
        mo[0] = 2e7 + 1;
        vm.expectRevert(abi.encodeWithSelector(IComposite.UnderMin.selector, address(aaa), 2e7, 2e7 + 1));
        k.redeem(1e17, alice, 0, mo);
        // both skipped: nothing out
        vm.expectRevert(IComposite.NothingOut.selector);
        k.redeem(1e17, alice, 3, new uint256[](2));
        vm.stopPrank();
        // more than held
        vm.prank(bob);
        vm.expectRevert();
        k.redeem(1, bob, 0, new uint256[](2));
    }

    function test_redeem_skip_leaves_the_asset_for_those_who_stay() public {
        Composite k = _make();
        uint256 before = bbb.balanceOf(alice);
        vm.prank(alice);
        uint256[] memory out = k.redeem(5e17, alice, 1, new uint256[](2)); // skip aaa
        assertEq(out[0], 0);
        assertEq(out[1], 25e18);
        assertEq(bbb.balanceOf(alice) - before, 25e18);
        assertEq(aaa.balanceOf(address(k)), 2e8); // all of it stays
        assertEq(k.totalSupply(), 5e17);
    }

    function test_redeem_dust_of_one_asset_still_exits() public {
        Composite k = _make();
        // one share-wei holds 0 of aaa (2e8/1e18 floors to 0) and 50 of bbb
        vm.prank(alice);
        uint256[] memory out = k.redeem(1, alice, 0, new uint256[](2));
        assertEq(out[0], 0);
        assertEq(out[1], 50);
    }

    // ----------------------------------------------------------------------------------------------------------
    // Rewards
    // ----------------------------------------------------------------------------------------------------------

    function test_claim_leg_in_token_rewards() public {
        MockToken rew = new MockToken("Reward", "RWD", 18);
        MockLaunch leg = new MockLaunch(address(rew));
        rew.mint(address(leg), 1e24);
        rew.mint(alice, 1e24);
        leg.mint(alice, 1e24);
        (address[] memory a, uint256[] memory u, uint256 mask) = _pair(address(leg), address(rew));
        vm.startPrank(alice);
        leg.approve(address(factory), type(uint256).max);
        rew.approve(address(factory), type(uint256).max);
        Composite k = Composite(payable(factory.create("L", "L", a, u, mask)));
        vm.stopPrank();
        assertFalse(k.wrapsNative());

        leg.accrue(address(k), 5e18);
        uint256 rewIndex = a[0] == address(rew) ? 0 : 1;
        vm.expectEmit(address(k));
        emit IComposite.Harvested(mask);
        k.harvest(mask);
        assertEq(rew.balanceOf(address(k)), 1e18 + 5e18);
        assertEq(k.previewRedeem(1e18)[rewIndex], 6e18);

        vm.expectRevert(IComposite.BadMask.selector);
        k.harvest(mask == 1 ? 2 : 1);
    }

    function test_claim_leg_in_native_is_wrapped_and_mint_is_strict() public {
        MockLaunch leg = new MockLaunch(address(0));
        vm.deal(address(leg), 100 ether);
        leg.mint(alice, 1e24);
        vm.deal(alice, 10 ether);
        vm.prank(alice);
        whype.deposit{value: 5 ether}();
        (address[] memory a, uint256[] memory u, uint256 mask) = _pair(address(leg), address(whype));
        vm.startPrank(alice);
        leg.approve(address(factory), type(uint256).max);
        whype.approve(address(factory), type(uint256).max);
        Composite k = Composite(payable(factory.create("N", "N", a, u, mask)));
        leg.approve(address(k), type(uint256).max);
        whype.approve(address(k), type(uint256).max);
        vm.stopPrank();
        assertTrue(k.wrapsNative());

        // native sent straight in is held until the next harvest or mint wraps it
        vm.deal(bob, 1 ether);
        vm.prank(bob);
        (bool ok,) = address(k).call{value: 0.25 ether}("");
        assertTrue(ok);
        leg.accrue(address(k), 0.75 ether);

        uint256 wIndex = a[0] == address(whype) ? 0 : 1;
        vm.prank(alice);
        uint256[] memory inA = k.mint(1e18, alice, _maxN(2));
        // the mint harvested and wrapped first: 1 WHYPE seeded + 1 native = 2 WHYPE per share
        assertEq(inA[wIndex], 2 ether);

        leg.breakIt();
        vm.prank(alice);
        vm.expectRevert(bytes("claim broken"));
        k.mint(1e18, alice, _maxN(2));
        // redeem makes no claim, so the exit stays open
        vm.prank(alice);
        k.redeem(1e17, alice, 0, new uint256[](2));
        // and harvest(0) wraps without claiming
        k.harvest(0);
    }

    function test_native_refused_without_a_native_leg() public {
        Composite k = _make();
        vm.deal(bob, 1 ether);
        vm.prank(bob);
        (bool ok, bytes memory ret) = address(k).call{value: 1}("");
        assertFalse(ok);
        assertEq(bytes4(ret), IComposite.UnexpectedNative.selector);
    }

    function test_reward_must_be_held() public {
        MockToken rew = new MockToken("Reward", "RWD", 18);
        MockLaunch leg = new MockLaunch(address(rew));
        leg.mint(alice, 1e24);
        address[] memory a = new address[](1);
        a[0] = address(leg);
        uint256[] memory u = new uint256[](1);
        u[0] = 1e18;
        vm.startPrank(alice);
        leg.approve(address(factory), type(uint256).max);
        vm.expectRevert(abi.encodeWithSelector(ICompositeFactory.RewardNotHeld.selector, address(leg), address(rew)));
        factory.create("x", "x", a, u, 1);
        // a native-paying leg must have WHYPE listed
        MockLaunch nat = new MockLaunch(address(0));
        nat.mint(alice, 1e24);
        nat.approve(address(factory), type(uint256).max);
        a[0] = address(nat);
        vm.expectRevert(abi.encodeWithSelector(ICompositeFactory.RewardNotHeld.selector, address(nat), address(whype)));
        factory.create("x", "x", a, u, 1);
        vm.stopPrank();
    }

    // ----------------------------------------------------------------------------------------------------------
    // Locks
    // ----------------------------------------------------------------------------------------------------------

    function test_reentry_is_refused_and_previews_revert_under_the_lock() public {
        ReentrantToken re = new ReentrantToken();
        re.mint(alice, 1e24);
        address[] memory a = new address[](1);
        a[0] = address(re);
        uint256[] memory u = new uint256[](1);
        u[0] = 1e18;
        vm.startPrank(alice);
        re.approve(address(factory), type(uint256).max);
        Composite k = Composite(payable(factory.create("R", "R", a, u, 0)));
        re.approve(address(k), type(uint256).max);
        vm.stopPrank();
        uint256[] memory mx = _maxN(1);
        for (uint8 m = 1; m <= 4; ++m) {
            re.arm(address(k), m);
            vm.prank(alice);
            vm.expectRevert(ReentrancyGuardTransient.ReentrancyGuardReentrantCall.selector);
            k.mint(1e18, alice, mx);
        }
    }

    // ----------------------------------------------------------------------------------------------------------
    // Permit
    // ----------------------------------------------------------------------------------------------------------

    function test_permit_uses_the_clone_domain() public {
        Composite k = _make();
        (address owner, uint256 pk) = makeAddrAndKey("owner");
        vm.prank(alice);
        k.transfer(owner, 1e17);
        bytes32 typehash =
            keccak256("Permit(address owner,address spender,uint256 value,uint256 nonce,uint256 deadline)");
        bytes32 structHash = keccak256(abi.encode(typehash, owner, bob, 1e17, 0, block.timestamp + 1));
        bytes32 digest = keccak256(abi.encodePacked("\x19\x01", k.DOMAIN_SEPARATOR(), structHash));
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(pk, digest);
        k.permit(owner, bob, 1e17, block.timestamp + 1, v, r, s);
        assertEq(k.allowance(owner, bob), 1e17);
        (, string memory name, string memory version, uint256 chainId, address verifying,,) = k.eip712Domain();
        assertEq(name, "Two");
        assertEq(version, "1");
        assertEq(chainId, block.chainid);
        assertEq(verifying, address(k));
    }

    // ----------------------------------------------------------------------------------------------------------
    // Fuzz: rounding never pays a round trip, whatever the numbers
    // ----------------------------------------------------------------------------------------------------------

    function testFuzz_round_trip_never_profits(uint256 seedA, uint256 seedB, uint256 shares, uint256 gift) public {
        seedA = bound(seedA, 1e6, 1e14);
        seedB = bound(seedB, 1e6, 1e30);
        shares = bound(shares, 1, 1e24);
        gift = bound(gift, 0, 1e12);
        aaa.mint(alice, seedA);
        bbb.mint(alice, seedB);
        vm.prank(alice);
        Composite k = Composite(payable(factory.create("F", "F", _two(), _units(seedA, seedB), 0)));
        aaa.mint(address(k), gift);
        aaa.mint(bob, 1e30);
        bbb.mint(bob, 1e40);
        vm.startPrank(bob);
        aaa.approve(address(k), type(uint256).max);
        bbb.approve(address(k), type(uint256).max);
        uint256[] memory inA = k.mint(shares, bob, _max());
        uint256 bA = aaa.balanceOf(bob);
        uint256 bB = bbb.balanceOf(bob);
        uint256 ka = aaa.balanceOf(address(k));
        uint256 kb = bbb.balanceOf(address(k));
        if (ka * shares / k.totalSupply() == 0 && kb * shares / k.totalSupply() == 0) {
            vm.stopPrank();
            return; // dust: a redeem would pay nothing
        }
        uint256[] memory outA = k.redeem(shares, bob, 0, new uint256[](2));
        vm.stopPrank();
        assertLe(outA[0], inA[0]);
        assertLe(outA[1], inA[1]);
        assertEq(aaa.balanceOf(bob) - bA, outA[0]);
        assertEq(bbb.balanceOf(bob) - bB, outA[1]);
        // the locked shares keep at least the floor inside
        assertGe(aaa.balanceOf(address(k)), 1);
    }

    // ----------------------------------------------------------------------------------------------------------
    // helpers
    // ----------------------------------------------------------------------------------------------------------

    function _pair(address leg, address reward)
        internal
        pure
        returns (address[] memory a, uint256[] memory u, uint256 mask)
    {
        a = new address[](2);
        u = new uint256[](2);
        if (leg < reward) {
            a[0] = leg;
            a[1] = reward;
            mask = 1;
        } else {
            a[0] = reward;
            a[1] = leg;
            mask = 2;
        }
        u[0] = 1e18;
        u[1] = 1e18;
    }

    function _maxN(uint256 n) internal pure returns (uint256[] memory m) {
        m = new uint256[](n);
        for (uint256 i; i < n; ++i) m[i] = type(uint256).max;
    }
}
