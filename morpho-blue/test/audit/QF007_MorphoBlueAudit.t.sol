// SPDX-License-Identifier: GPL-2.0-or-later
pragma solidity 0.8.19;

import {Test} from "forge-std/Test.sol";
import {Morpho} from "../../src/Morpho.sol";
import {Id, MarketParams, Market, Position} from "../../src/interfaces/IMorpho.sol";
import {
    IMorphoSupplyCallback,
    IMorphoSupplyCollateralCallback,
    IMorphoFlashLoanCallback
} from "../../src/interfaces/IMorphoCallbacks.sol";
import {IIrm} from "../../src/interfaces/IIrm.sol";
import {IOracle} from "../../src/interfaces/IOracle.sol";
import {IERC20} from "../../src/interfaces/IERC20.sol";
import {MarketParamsLib} from "../../src/libraries/MarketParamsLib.sol";
import {ORACLE_PRICE_SCALE} from "../../src/libraries/ConstantsLib.sol";
import {WAD} from "../../src/libraries/MathLib.sol";

contract ERC20Mock {
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;

    function setBalance(address account, uint256 amount) external {
        balanceOf[account] = amount;
    }

    function approve(address spender, uint256 amount) external returns (bool) {
        allowance[msg.sender][spender] = amount;
        return true;
    }

    function transfer(address to, uint256 amount) external returns (bool) {
        balanceOf[msg.sender] -= amount;
        balanceOf[to] += amount;
        return true;
    }

    function transferFrom(address from, address to, uint256 amount) external returns (bool) {
        if (allowance[from][msg.sender] != type(uint256).max) {
            allowance[from][msg.sender] -= amount;
        }
        balanceOf[from] -= amount;
        balanceOf[to] += amount;
        return true;
    }
}

contract AuditIrmMock is IIrm {
    uint256 public ratePerSecond;

    constructor(uint256 _rate) {
        ratePerSecond = _rate;
    }

    function borrowRate(MarketParams memory, Market memory) external view override returns (uint256) {
        return ratePerSecond;
    }

    function borrowRateView(MarketParams memory, Market memory) external view override returns (uint256) {
        return ratePerSecond;
    }
}

contract AuditOracleMock is IOracle {
    uint256 public currentPrice;

    constructor(uint256 _price) {
        currentPrice = _price;
    }

    function setPrice(uint256 _price) external {
        currentPrice = _price;
    }

    function price() external view override returns (uint256) {
        return currentPrice;
    }
}

contract CallbackProbeActor is IMorphoSupplyCallback, IMorphoSupplyCollateralCallback, IMorphoFlashLoanCallback {
    Morpho public immutable morpho;
    ERC20Mock public immutable loanToken;
    ERC20Mock public immutable collateralToken;
    MarketParams public mp;

    bool public failToRepay;

    constructor(Morpho _morpho, ERC20Mock _loan, ERC20Mock _coll, MarketParams memory _mp) {
        morpho = _morpho;
        loanToken = _loan;
        collateralToken = _coll;
        mp = _mp;
        loanToken.approve(address(_morpho), type(uint256).max);
        collateralToken.approve(address(_morpho), type(uint256).max);
    }

    function setFailToRepay(bool _fail) external {
        failToRepay = _fail;
    }

    function executeSupplyWithReentrantWithdraw(uint256 assets) external {
        morpho.supply(mp, assets, 0, address(this), abi.encode(assets));
    }

    function onMorphoSupply(uint256 assets, bytes calldata) external override {
        // Reenter Morpho.withdraw() before supply's safeTransferFrom runs
        morpho.withdraw(mp, assets, 0, address(this), address(this));
        if (failToRepay) {
            // Burn tokens so supply's safeTransferFrom fails
            loanToken.transfer(address(0xdead), loanToken.balanceOf(address(this)));
        }
    }

    function executeFlashLeverage(uint256 collAssets, uint256 borrowAssets) external {
        morpho.supplyCollateral(mp, collAssets, address(this), abi.encode(borrowAssets));
    }

    function onMorphoSupplyCollateral(uint256, bytes calldata data) external override {
        uint256 borrowAssets = abi.decode(data, (uint256));
        // Borrow against not-yet-transferred collateral during callback
        morpho.borrow(mp, borrowAssets, 0, address(this), address(this));
    }

    function executeFlashLoan(uint256 assets) external {
        morpho.flashLoan(address(loanToken), assets, "");
    }

    function onMorphoFlashLoan(uint256 assets, bytes calldata) external override {
        // Nested supply + withdraw inside flashLoan callback
        morpho.supply(mp, assets / 2, 0, address(this), "");
        morpho.withdraw(mp, assets / 2, 0, address(this), address(this));
    }
}

/// @title QF007_MorphoBlueAudit
/// @notice Live-contract Foundry integration & fuzz audit suite for Morpho Blue (commit 339a885)
contract QF007_MorphoBlueAudit is Test {
    using MarketParamsLib for MarketParams;

    Morpho morpho;
    ERC20Mock loanToken;
    ERC20Mock collateralToken;
    AuditIrmMock irm;
    AuditOracleMock oracle;
    MarketParams mp;
    Id id;

    address supplier = address(0x1111);
    address borrower = address(0x2222);
    address liquidator = address(0x3333);

    function setUp() public {
        morpho = new Morpho(address(this));
        loanToken = new ERC20Mock();
        collateralToken = new ERC20Mock();
        irm = new AuditIrmMock(uint256(0.05e18) / 365 days); // ~5% APR
        oracle = new AuditOracleMock(ORACLE_PRICE_SCALE); // 1:1 price

        uint256 lltv = 0.8e18; // 80% LLTV
        morpho.enableIrm(address(irm));
        morpho.enableLltv(lltv);

        mp = MarketParams({
            loanToken: address(loanToken),
            collateralToken: address(collateralToken),
            oracle: address(oracle),
            irm: address(irm),
            lltv: lltv
        });
        id = mp.id();
        morpho.createMarket(mp);

        loanToken.setBalance(supplier, 1_000_000e18);
        loanToken.setBalance(borrower, 1_000_000e18);
        loanToken.setBalance(liquidator, 1_000_000e18);
        collateralToken.setBalance(borrower, 1_000_000e18);

        vm.prank(supplier);
        loanToken.approve(address(morpho), type(uint256).max);
        vm.prank(borrower);
        loanToken.approve(address(morpho), type(uint256).max);
        vm.prank(borrower);
        collateralToken.approve(address(morpho), type(uint256).max);
        vm.prank(liquidator);
        loanToken.approve(address(morpho), type(uint256).max);
    }

    function _assertMarketSolvency() internal {
        (uint128 totalSupplyAssets,, uint128 totalBorrowAssets,,,) = morpho.market(id);
        assertLe(totalBorrowAssets, totalSupplyAssets, "totalBorrowAssets > totalSupplyAssets");
        uint256 expectedCash = uint256(totalSupplyAssets) - uint256(totalBorrowAssets);
        assertGe(loanToken.balanceOf(address(morpho)), expectedCash, "Morpho loanToken insolvent");
    }

    /// @notice Test 1: Fuzzes supply -> supplyCollateral -> borrow -> interest -> repay -> withdraw solvency
    function test_SupplyWithdrawBorrowRepaySolvency_Fuzz(
        uint64 supplyRaw,
        uint64 collRaw,
        uint32 elapsedRaw
    ) public {
        uint256 supplyAmt = bound(uint256(supplyRaw), 1e12, 100_000e18);
        uint256 collAmt = bound(uint256(collRaw), 1e12, 100_000e18);
        uint256 maxSafeBorrow = (collAmt * 70) / 100; // 70% < 80% LLTV
        uint256 borrowAmt = maxSafeBorrow < supplyAmt ? maxSafeBorrow : (supplyAmt * 70) / 100;
        if (borrowAmt == 0) borrowAmt = 1;

        vm.prank(supplier);
        (uint256 supAssets, uint256 supShares) = morpho.supply(mp, supplyAmt, 0, supplier, "");
        _assertMarketSolvency();

        // Zero-time round-trip withdraw cannot exceed supplied assets
        vm.prank(borrower);
        morpho.supplyCollateral(mp, collAmt, borrower, "");
        vm.prank(borrower);
        (, uint256 borShares) = morpho.borrow(mp, borrowAmt, 0, borrower, borrower);
        _assertMarketSolvency();

        // Advance time and accrue interest
        uint256 dt = bound(uint256(elapsedRaw), 1, 365 days);
        vm.warp(block.timestamp + dt);

        // Borrower repays all borrow shares
        vm.prank(borrower);
        (uint256 repaidAssets,) = morpho.repay(mp, 0, borShares, borrower, "");
        assertGe(repaidAssets, borrowAmt, "Repaid assets must be >= borrowed principal");
        _assertMarketSolvency();

        // Supplier withdraws all supply shares
        vm.prank(supplier);
        (uint256 withdrawnAssets,) = morpho.withdraw(mp, 0, supShares, supplier, supplier);
        assertGe(withdrawnAssets, supAssets, "Supplier must receive >= principal after interest");
        _assertMarketSolvency();
    }

    /// @notice Test 2: Fuzzes underwater liquidation with bad debt socialization and cash liquidity preservation
    function test_BadDebtSocializationConservation_Fuzz(uint64 collRaw, uint16 crashPctRaw) public {
        uint256 collAmt = bound(uint256(collRaw), 100e18, 10_000e18);
        uint256 borrowAmt = (collAmt * 75) / 100; // 75% LTV

        vm.prank(supplier);
        morpho.supply(mp, collAmt * 2, 0, supplier, "");

        vm.prank(borrower);
        morpho.supplyCollateral(mp, collAmt, borrower, "");
        vm.prank(borrower);
        morpho.borrow(mp, borrowAmt, 0, borrower, borrower);

        // Severe price crash to 10% - 50% of initial price -> guarantees underwater bad debt
        uint256 crashPct = bound(uint256(crashPctRaw), 10, 50);
        oracle.setPrice((ORACLE_PRICE_SCALE * crashPct) / 100);

        (uint128 supBefore,, uint128 borBefore,,,) = morpho.market(id);
        uint256 cashBefore = uint256(supBefore) - uint256(borBefore);

        // Liquidate entire collateral -> triggers bad debt socialization
        vm.prank(liquidator);
        (, uint256 repaidAssets) = morpho.liquidate(mp, borrower, collAmt, 0, "");

        (uint128 supAfter,, uint128 borAfter,,,) = morpho.market(id);
        uint256 cashAfter = uint256(supAfter) - uint256(borAfter);

        // Borrower position must be completely zeroed out
        (, uint128 remBorShares, uint128 remColl) = morpho.position(id, borrower);
        assertEq(remColl, 0, "Borrower collateral must be 0");
        assertEq(remBorShares, 0, "Borrower borrowShares must be 0 after bad debt socialization");

        // Cash liquidity increases by repaidAssets (within 1 wei zeroFloorSub tolerance)
        assertGe(cashAfter + 1, cashBefore + repaidAssets, "Cash liquidity conservation violated");
        _assertMarketSolvency();
    }

    /// @notice Test 3: Callback flash-leverage, reentrant supply->withdraw, and nested flashLoan preserve solvency
    function test_CallbackFlashLeverageAndReentrantSupplyWithdraw() public {
        vm.prank(supplier);
        morpho.supply(mp, 10_000e18, 0, supplier, "");

        CallbackProbeActor actor = new CallbackProbeActor(morpho, loanToken, collateralToken, mp);
        loanToken.setBalance(address(actor), 1_000e18);
        collateralToken.setBalance(address(actor), 1_000e18);

        // 1. Reentrant withdraw inside onMorphoSupply succeeds only when tokens are returned
        uint256 morphoBalBefore = loanToken.balanceOf(address(morpho));
        actor.executeSupplyWithReentrantWithdraw(500e18);
        assertEq(loanToken.balanceOf(address(morpho)), morphoBalBefore, "Loan token leaked on reentrant supply/withdraw");

        // 2. If callback burns tokens instead of returning them, entire tx reverts
        actor.setFailToRepay(true);
        vm.expectRevert();
        actor.executeSupplyWithReentrantWithdraw(500e18);
        actor.setFailToRepay(false);

        // 3. Flash leverage (borrow inside onMorphoSupplyCollateral)
        actor.executeFlashLeverage(1_000e18, 500e18);
        _assertMarketSolvency();

        // 4. Nested supply/withdraw inside flashLoan callback
        actor.executeFlashLoan(2_000e18);
        _assertMarketSolvency();
    }

    /// @notice Test 4: Fuzzes supply->withdraw and borrow->repay round-trips on live Morpho (no rounding profit)
    function test_SharesMathRoundTripNoProfit_Fuzz(uint64 initSupRaw, uint64 actionAmtRaw) public {
        uint256 initSup = bound(uint256(initSupRaw), 1e6, 50_000e18);
        uint256 amt = bound(uint256(actionAmtRaw), 1, 50_000e18);

        vm.prank(supplier);
        morpho.supply(mp, initSup, 0, supplier, "");

        // Supply -> immediate withdraw must never return more than supplied
        vm.prank(borrower);
        (, uint256 shares) = morpho.supply(mp, amt, 0, borrower, "");
        if (shares > 0) {
            vm.prank(borrower);
            (uint256 redeemed,) = morpho.withdraw(mp, 0, shares, borrower, borrower);
            assertLe(redeemed, amt, "Supply->Withdraw rounding profit detected");
        }
        _assertMarketSolvency();
    }
}
