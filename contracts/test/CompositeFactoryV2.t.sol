// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Test} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC20Errors} from "@openzeppelin/contracts/interfaces/draft-IERC6093.sol";
import {Clones} from "@openzeppelin/contracts/proxy/Clones.sol";
import {ReentrancyGuardTransient} from "@openzeppelin/contracts/utils/ReentrancyGuardTransient.sol";

import {Composite} from "../src/Composite.sol";
import {CompositeFactory} from "../src/CompositeFactory.sol";
import {CompositeFactoryV2} from "../src/CompositeFactoryV2.sol";
import {IComposite} from "../src/interfaces/IComposite.sol";
import {ICompositeFactory} from "../src/interfaces/ICompositeFactory.sol";
import {ICompositeFactoryV2} from "../src/interfaces/ICompositeFactoryV2.sol";
import {Exact} from "../src/libraries/Exact.sol";
import {MockToken, FeeToken, MockWHYPE} from "./Mocks.sol";
import {MockBurnToken, FakeBurnToken, HalfBurnToken, TaxedBurnToken, ReentrantBurnToken} from "./MocksV2.sol";
import {CompositeTest} from "./Composite.t.sol";
import {ReviewCompositeTest} from "./ReviewComposite.t.sol";

uint256 constant BURN = 10_000e18;

/// @notice Every CompositeTest test again, against CompositeFactoryV2: create, the registry, the composites it makes
///         and their mint, redeem, rewards, permit and rounding behave exactly as with the first factory. alice and bob
///         hold the burn token and have approved the new factory for it, so each create also burns.
contract CompositeV2Test is CompositeTest {
    MockBurnToken zen;

    function setUp() public override {
        super.setUp();
        zen = new MockBurnToken();
        CompositeFactoryV2 v2 = new CompositeFactoryV2(address(whype), address(zen), BURN);
        factory = CompositeFactory(address(v2)); // same ABI for everything CompositeTest calls
        for (uint256 i; i < 2; ++i) {
            address u = i == 0 ? alice : bob;
            zen.mint(u, 1_000_000e18);
            vm.startPrank(u);
            zen.approve(address(v2), type(uint256).max);
            aaa.approve(address(v2), type(uint256).max);
            bbb.approve(address(v2), type(uint256).max);
            vm.stopPrank();
        }
    }

    /// The inherited tests run against the new factory, and each create there burned.
    function test_v2_is_the_factory_under_test() public {
        uint256 supply = zen.totalSupply();
        Composite k = _make();
        assertEq(k.factory(), address(factory));
        assertEq(CompositeFactoryV2(address(factory)).burnToken(), address(zen));
        assertEq(supply - zen.totalSupply(), BURN);
    }
}

/// @notice ReviewCompositeTest again, against CompositeFactoryV2.
contract ReviewCompositeV2Test is ReviewCompositeTest {
    function setUp() public override {
        super.setUp();
        MockBurnToken zen = new MockBurnToken();
        CompositeFactoryV2 v2 = new CompositeFactoryV2(address(whype), address(zen), BURN);
        factory = CompositeFactory(address(v2));
        address[3] memory us = [alice, bob, mallory];
        for (uint256 i; i < 3; ++i) {
            zen.mint(us[i], 1_000_000e18);
            vm.prank(us[i]);
            zen.approve(address(v2), type(uint256).max);
        }
    }
}

/// @notice The burn itself, and what the new factory shares (and does not share) with the first one.
contract CompositeFactoryV2Test is Test {
    CompositeFactoryV2 v2;
    MockBurnToken zen;
    MockWHYPE whype;
    MockToken aaa; // 8 decimals
    MockToken bbb; // 18 decimals
    address alice = makeAddr("alice");
    address bob = makeAddr("bob");

    function setUp() public {
        whype = new MockWHYPE();
        zen = new MockBurnToken();
        v2 = new CompositeFactoryV2(address(whype), address(zen), BURN);
        bbb = new MockToken("Beta", "BBB", 18);
        aaa = new MockToken("Alpha", "AAA", 8);
        while (address(aaa) > address(bbb)) aaa = new MockToken("Alpha", "AAA", 8);
        aaa.mint(alice, 1_000_000e8);
        bbb.mint(alice, 1_000_000e18);
        zen.mint(alice, 50_000e18);
        zen.mint(bob, 1_000_000e18); // bob holds, to keep the supply from being alice's alone
        vm.startPrank(alice);
        aaa.approve(address(v2), type(uint256).max);
        bbb.approve(address(v2), type(uint256).max);
        vm.stopPrank();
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

    function _approveBurn(address who, uint256 amount) internal {
        vm.prank(who);
        zen.approve(address(v2), amount);
    }

    function _create(address who) internal returns (Composite k) {
        vm.prank(who);
        k = Composite(payable(v2.create("Two", "TWO", _two(), _units(2e8, 50e18), 0)));
    }

    // ----------------------------------------------------------------------------------------------------------
    // Deployment
    // ----------------------------------------------------------------------------------------------------------

    function test_constructor_wiring_and_checks() public {
        assertEq(v2.burnToken(), address(zen));
        assertEq(v2.burnAmount(), BURN);
        assertEq(v2.wrapped(), address(whype));
        assertEq(v2.MIN_UNITS(), 1e6);
        assertEq(v2.MAX_ASSETS(), 16);
        assertEq(v2.count(), 0);
        Composite impl = Composite(payable(v2.implementation()));
        assertEq(impl.factory(), address(v2), "the implementation answers to the new factory");
        assertEq(impl.wrapped(), address(whype));

        vm.expectRevert(abi.encodeWithSelector(ICompositeFactory.NoCode.selector, address(0xBEEF)));
        new CompositeFactoryV2(address(0xBEEF), address(zen), BURN);
        vm.expectRevert(abi.encodeWithSelector(ICompositeFactory.NoCode.selector, address(0xBEEF)));
        new CompositeFactoryV2(address(whype), address(0xBEEF), BURN);
        vm.expectRevert(ICompositeFactoryV2.NoBurn.selector);
        new CompositeFactoryV2(address(whype), address(zen), 0);
    }

    // ----------------------------------------------------------------------------------------------------------
    // The burn
    // ----------------------------------------------------------------------------------------------------------

    function test_create_burns_exactly_and_supply_drops() public {
        _approveBurn(alice, BURN);
        uint256 supply = zen.totalSupply();
        uint256 bal = zen.balanceOf(alice);
        address predicted = v2.nextComposite();

        uint256[] memory birth = _units(2e8, 50e18);
        vm.expectEmit(address(v2));
        emit ICompositeFactoryV2.Burned(alice, predicted, BURN);
        vm.expectEmit(address(v2));
        emit ICompositeFactory.CompositeCreated(predicted, alice, 1, _two(), birth, 0, "Two", "TWO");
        Composite k = _create(alice);

        assertEq(address(k), predicted);
        assertEq(supply - zen.totalSupply(), BURN, "totalSupply fell by exactly the burn");
        assertEq(bal - zen.balanceOf(alice), BURN, "the creator paid exactly the burn");
        assertEq(zen.balanceOf(address(v2)), 0, "the factory keeps none");
        assertEq(zen.allowance(alice, address(v2)), 0, "the exact allowance is used up");
        assertEq(k.balanceOf(alice), 1e18 - 1e15);
        assertEq(v2.count(), 1);
        assertTrue(v2.isComposite(address(k)));
        assertEq(v2.compositeAt(1), address(k));
        assertEq(v2.indexOf(address(k)), 1);
    }

    function test_every_create_burns_again() public {
        _approveBurn(alice, type(uint256).max);
        uint256 supply = zen.totalSupply();
        for (uint256 i; i < 3; ++i) _create(alice);
        assertEq(supply - zen.totalSupply(), 3 * BURN);
        assertEq(v2.count(), 3);
    }

    function test_reverts_without_allowance() public {
        _approveBurn(alice, BURN - 1);
        vm.expectRevert(
            abi.encodeWithSelector(IERC20Errors.ERC20InsufficientAllowance.selector, address(v2), BURN - 1, BURN)
        );
        _create(alice);

        _approveBurn(alice, 0);
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InsufficientAllowance.selector, address(v2), 0, BURN));
        _create(alice);
        assertEq(v2.count(), 0);
    }

    function test_reverts_without_balance() public {
        address carol = makeAddr("carol");
        aaa.mint(carol, 2e8);
        bbb.mint(carol, 50e18);
        zen.mint(carol, BURN - 1);
        vm.startPrank(carol);
        aaa.approve(address(v2), type(uint256).max);
        bbb.approve(address(v2), type(uint256).max);
        zen.approve(address(v2), type(uint256).max);
        vm.expectRevert(
            abi.encodeWithSelector(IERC20Errors.ERC20InsufficientBalance.selector, carol, BURN - 1, BURN)
        );
        v2.create("Two", "TWO", _two(), _units(2e8, 50e18), 0);
        vm.stopPrank();
        assertEq(v2.count(), 0);
        assertEq(zen.balanceOf(carol), BURN - 1);
    }

    function test_nothing_stays_in_the_factory() public {
        _approveBurn(alice, BURN);
        Composite k = _create(alice);
        assertEq(zen.balanceOf(address(v2)), 0);
        assertEq(aaa.balanceOf(address(v2)), 0);
        assertEq(bbb.balanceOf(address(v2)), 0);
        assertEq(address(v2).balance, 0);
        assertEq(aaa.balanceOf(address(k)), 2e8, "the seed goes straight to the composite");
        assertEq(bbb.balanceOf(address(k)), 50e18);
        // and the factory takes no native HYPE at all
        vm.deal(alice, 1 ether);
        vm.prank(alice);
        (bool ok,) = address(v2).call{value: 1}("");
        assertFalse(ok);
    }

    function test_tokens_sent_to_the_factory_by_mistake_go_into_the_next_burn() public {
        vm.prank(bob);
        zen.transfer(address(v2), 7e18);
        _approveBurn(alice, BURN);
        uint256 supply = zen.totalSupply();
        uint256 bal = zen.balanceOf(alice);
        address predicted = v2.nextComposite();
        vm.expectEmit(address(v2));
        emit ICompositeFactoryV2.Burned(alice, predicted, BURN + 7e18);
        _create(alice);
        assertEq(bal - zen.balanceOf(alice), BURN, "the creator still pays exactly the burn");
        assertEq(supply - zen.totalSupply(), BURN + 7e18);
        assertEq(zen.balanceOf(address(v2)), 0);
    }

    function test_a_failed_create_burns_nothing() public {
        _approveBurn(alice, BURN);
        FeeToken fee = new FeeToken();
        fee.mint(alice, 1e24);
        vm.prank(alice);
        fee.approve(address(v2), type(uint256).max);
        address[] memory a = new address[](1);
        a[0] = address(fee);
        uint256[] memory u = new uint256[](1);
        u[0] = 1e18;
        uint256 supply = zen.totalSupply();
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(Exact.Inexact.selector, address(fee)));
        v2.create("x", "x", a, u, 0);
        assertEq(zen.totalSupply(), supply);
        assertEq(zen.balanceOf(alice), 50_000e18);
        assertEq(zen.allowance(alice, address(v2)), BURN);
    }

    function test_recipe_checks_come_before_the_burn() public {
        // no allowance at all: a bad recipe still reverts with its own error, not the token's
        address[] memory a = _two();
        vm.startPrank(alice);
        vm.expectRevert(ICompositeFactory.BadLength.selector);
        v2.create("x", "x", a, new uint256[](1), 0);
        vm.expectRevert(abi.encodeWithSelector(ICompositeFactory.BelowFloor.selector, address(bbb)));
        v2.create("x", "x", a, _units(1e6, 1e6 - 1), 0);
        vm.expectRevert(ICompositeFactory.BadMask.selector);
        v2.create("x", "x", a, _units(1e6, 1e6), 4);
        vm.stopPrank();
    }

    function test_burn_token_as_one_of_the_assets() public {
        // a composite may hold the burn token too: approve the burn plus its units
        address[] memory a = new address[](2);
        (a[0], a[1]) = address(aaa) < address(zen) ? (address(aaa), address(zen)) : (address(zen), address(aaa));
        uint256[] memory u = new uint256[](2);
        uint256 zenUnits = 100e18;
        for (uint256 i; i < 2; ++i) u[i] = a[i] == address(zen) ? zenUnits : 2e8;

        _approveBurn(alice, BURN); // the burn alone: the seed's pull then fails
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InsufficientAllowance.selector, address(v2), 0, zenUnits));
        v2.create("Z", "Z", a, u, 0);

        _approveBurn(alice, BURN + zenUnits);
        uint256 supply = zen.totalSupply();
        uint256 bal = zen.balanceOf(alice);
        vm.prank(alice);
        Composite k = Composite(payable(v2.create("Z", "Z", a, u, 0)));
        assertEq(zen.balanceOf(address(k)), zenUnits, "the composite holds its units");
        assertEq(supply - zen.totalSupply(), BURN, "only the burn is destroyed");
        assertEq(bal - zen.balanceOf(alice), BURN + zenUnits);
        assertEq(zen.balanceOf(address(v2)), 0);
    }

    function testFuzz_burn_is_exact(uint256 stray, uint256 extra, uint8 creates) public {
        stray = bound(stray, 0, 1e30);
        extra = bound(extra, 0, 1e30);
        creates = uint8(bound(creates, 1, 4));
        if (stray != 0) zen.mint(address(v2), stray);
        zen.mint(alice, extra);
        _approveBurn(alice, type(uint256).max);
        uint256 supply = zen.totalSupply();
        uint256 bal = zen.balanceOf(alice);
        for (uint256 i; i < creates; ++i) _create(alice);
        assertEq(bal - zen.balanceOf(alice), uint256(creates) * BURN);
        assertEq(supply - zen.totalSupply(), uint256(creates) * BURN + stray);
        assertEq(zen.balanceOf(address(v2)), 0);
    }

    // ----------------------------------------------------------------------------------------------------------
    // A burn token that misbehaves makes create revert
    // ----------------------------------------------------------------------------------------------------------

    function _withToken(address token) internal returns (CompositeFactoryV2 f) {
        f = new CompositeFactoryV2(address(whype), token, BURN);
        MockToken(token).mint(alice, 1_000_000e18);
        vm.startPrank(alice);
        IERC20(token).approve(address(f), type(uint256).max);
        aaa.approve(address(f), type(uint256).max);
        bbb.approve(address(f), type(uint256).max);
        vm.stopPrank();
    }

    function test_a_burn_that_does_not_lower_the_supply_reverts() public {
        CompositeFactoryV2 f = _withToken(address(new FakeBurnToken()));
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(ICompositeFactoryV2.BurnFailed.selector, 0, BURN));
        f.create("Two", "TWO", _two(), _units(2e8, 50e18), 0);

        f = _withToken(address(new HalfBurnToken()));
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(ICompositeFactoryV2.BurnFailed.selector, BURN / 2, BURN));
        f.create("Two", "TWO", _two(), _units(2e8, 50e18), 0);
    }

    function test_a_taxed_burn_token_reverts() public {
        CompositeFactoryV2 f = _withToken(address(new TaxedBurnToken()));
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(ICompositeFactoryV2.BurnInexact.selector, BURN - BURN / 100, BURN));
        f.create("Two", "TWO", _two(), _units(2e8, 50e18), 0);
    }

    function test_a_token_without_burn_reverts() public {
        CompositeFactoryV2 f = _withToken(address(new MockToken("NoBurn", "NB", 18)));
        vm.prank(alice);
        vm.expectRevert();
        f.create("Two", "TWO", _two(), _units(2e8, 50e18), 0);
        assertEq(f.count(), 0);
    }

    function test_reentry_through_the_burn_token_is_refused() public {
        ReentrantBurnToken re = new ReentrantBurnToken();
        CompositeFactoryV2 f = _withToken(address(re));
        re.arm(address(f), abi.encodeCall(f.create, ("In", "IN", _two(), _units(2e8, 50e18), 0)));
        vm.prank(alice);
        vm.expectRevert(ReentrancyGuardTransient.ReentrancyGuardReentrantCall.selector);
        f.create("Two", "TWO", _two(), _units(2e8, 50e18), 0);
    }

    // ----------------------------------------------------------------------------------------------------------
    // The first factory, side by side
    // ----------------------------------------------------------------------------------------------------------

    /// Why the new factory brings its own implementation: a Composite answers to the factory that deployed it, so the
    /// first factory's implementation cannot be initialised by the new one (or anyone else).
    function test_the_first_factorys_implementation_answers_only_to_it() public {
        CompositeFactory v1 = new CompositeFactory(address(whype));
        address clone = Clones.clone(v1.implementation());
        vm.prank(address(v2));
        vm.expectRevert(IComposite.NotFactory.selector);
        IComposite(clone).initialize("a", "b", _two(), 0, false, alice);
        assertTrue(v2.implementation() != v1.implementation());
    }

    function test_registries_are_separate_and_v1_still_burns_nothing() public {
        CompositeFactory v1 = new CompositeFactory(address(whype));
        vm.startPrank(alice);
        aaa.approve(address(v1), type(uint256).max);
        bbb.approve(address(v1), type(uint256).max);
        zen.approve(address(v2), BURN);
        vm.stopPrank();
        uint256 supply = zen.totalSupply();
        vm.prank(alice);
        address k1 = v1.create("One", "ONE", _two(), _units(2e8, 50e18), 0);
        assertEq(zen.totalSupply(), supply, "the first factory burns nothing");
        Composite k2 = _create(alice);
        assertEq(supply - zen.totalSupply(), BURN);
        assertTrue(v1.isComposite(k1) && !v1.isComposite(address(k2)));
        assertTrue(v2.isComposite(address(k2)) && !v2.isComposite(k1));
        assertEq(v1.count(), 1);
        assertEq(v2.count(), 1);
        assertTrue(k1 != address(k2), "same index, different implementation, different address");
    }

    function test_gas_of_a_create() public {
        CompositeFactory v1 = new CompositeFactory(address(whype));
        vm.startPrank(alice);
        aaa.approve(address(v1), type(uint256).max);
        bbb.approve(address(v1), type(uint256).max);
        zen.approve(address(v2), BURN);
        uint256 g = gasleft();
        v1.create("One", "ONE", _two(), _units(2e8, 50e18), 0);
        uint256 g1 = g - gasleft();
        g = gasleft();
        v2.create("Two", "TWO", _two(), _units(2e8, 50e18), 0);
        uint256 g2 = g - gasleft();
        vm.stopPrank();
        emit log_named_uint("gas, create on the first factory", g1);
        emit log_named_uint("gas, create on v2 (with the burn)", g2);
    }
}
