// SPDX-License-Identifier: AGPL-3.0-or-later
pragma solidity 0.6.12;

import {Vat} from "../lib/dss/src/vat.sol";
import {Dog} from "../lib/dss/src/dog.sol";
import {Clipper} from "../lib/dss/src/clip.sol";
import {Vow} from "../lib/dss/src/vow.sol";
import {Dai} from "../lib/dss/src/dai.sol";
import {DaiJoin} from "../lib/dss/src/join.sol";
import {Spotter} from "../lib/dss/src/spot.sol";
import {LinearDecrease} from "../lib/dss/src/abaci.sol";
import {DssFlash} from "../lib/dss-flash/src/flash.sol";
import {IERC3156FlashBorrower} from "../lib/dss-flash/src/interface/IERC3156FlashBorrower.sol";
import {IVatDaiFlashBorrower} from "../lib/dss-flash/src/interface/IVatDaiFlashLender.sol";

interface Vm {
    function warp(uint256) external;
    function expectRevert(bytes calldata) external;
}

contract MockPip {
    bytes32 public val;
    bool public has;

    constructor(uint256 priceWad) public {
        val = bytes32(priceWad);
        has = true;
    }

    function setPrice(uint256 priceWad) external {
        val = bytes32(priceWad);
    }

    function peek() external view returns (bytes32, bool) {
        return (val, has);
    }
}

contract ReentrantClipperCallee {
    Clipper public clip;
    bool public attemptReenter;

    constructor(Clipper _clip) public {
        clip = _clip;
    }

    function setAttemptReenter(bool _v) external {
        attemptReenter = _v;
    }

    function clipperCall(address, uint256, uint256, bytes calldata data) external {
        if (attemptReenter) {
            uint256 id = abi.decode(data, (uint256));
            // Attempt to reenter Clipper.take() during flash auction callback
            clip.take(id, 1, type(uint256).max, address(this), "");
        }
    }
}

contract FlashBorrowerMock is IERC3156FlashBorrower, IVatDaiFlashBorrower {
    DssFlash public flash;
    Dai public dai;
    Vat public vat;
    bool public attemptReenter;

    constructor(DssFlash _flash, Dai _dai, Vat _vat) public {
        flash = _flash;
        dai = _dai;
        vat = _vat;
    }

    function setAttemptReenter(bool _v) external {
        attemptReenter = _v;
    }

    function onFlashLoan(address, address token, uint256 amount, uint256 fee, bytes calldata)
        external
        override
        returns (bytes32)
    {
        if (attemptReenter) {
            flash.flashLoan(this, token, 1, "");
        }
        dai.approve(address(flash), amount + fee);
        return flash.CALLBACK_SUCCESS();
    }

    function onVatDaiFlashLoan(address, uint256 amount, uint256 fee, bytes calldata)
        external
        override
        returns (bytes32)
    {
        if (attemptReenter) {
            flash.vatDaiFlashLoan(this, 1, "");
        }
        vat.move(address(this), address(flash), amount + fee);
        return flash.CALLBACK_SUCCESS_VAT_DAI();
    }
}

/// @title QF006_SkyDssAudit
/// @notice Integration & fuzz audit suite directly exercising pinned Sky/MakerDAO Vat, Dog, Clipper, and DssFlash
contract QF006_SkyDssAudit {
    Vm constant vm = Vm(address(uint160(uint256(keccak256("hevm cheat code")))));

    uint256 constant WAD = 10 ** 18;
    uint256 constant RAY = 10 ** 27;
    uint256 constant RAD = 10 ** 45;

    bytes32 constant ILK = "ETH-A";

    Vat vat;
    Dog dog;
    Clipper clip;
    Vow vow;
    Dai dai;
    DaiJoin daiJoin;
    Spotter spotter;
    MockPip pip;
    LinearDecrease calc;
    DssFlash flash;

    function setUp() public {
        vm.warp(1000);

        vat = new Vat();
        vow = new Vow(address(vat), address(0), address(0));
        dog = new Dog(address(vat));
        spotter = new Spotter(address(vat));
        pip = new MockPip(2000 * WAD); // $2,000/ETH
        calc = new LinearDecrease();
        calc.file("tau", 3600); // 1 hour linear decrease

        clip = new Clipper(address(vat), address(spotter), address(dog), ILK);
        dai = new Dai(1);
        daiJoin = new DaiJoin(address(vat), address(dai));
        flash = new DssFlash(address(daiJoin));

        // Wire permissions
        vat.rely(address(dog));
        vat.rely(address(clip));
        vat.rely(address(spotter));
        vat.rely(address(daiJoin));
        vat.rely(address(flash));
        dai.rely(address(daiJoin));
        vow.rely(address(dog));
        dog.rely(address(clip));
        clip.rely(address(dog));

        // Configure Vat
        vat.init(ILK);
        vat.file("Line", 10_000_000 * RAD);
        vat.file(ILK, "line", 5_000_000 * RAD);
        vat.file(ILK, "dust", 100 * RAD);

        // Configure Spotter (150% mat)
        spotter.file(ILK, "pip", address(pip));
        spotter.file(ILK, "mat", 15 * RAY / 10);
        spotter.poke(ILK);

        // Configure Dog
        dog.file("vow", address(vow));
        dog.file("Hole", 2_000_000 * RAD);
        dog.file(ILK, "hole", 1_000_000 * RAD);
        dog.file(ILK, "chop", 113 * WAD / 100); // 13% liquidation penalty
        dog.file(ILK, "clip", address(clip));

        // Configure Clipper
        clip.file("vow", address(vow));
        clip.file("calc", address(calc));
        clip.file("buf", 12 * RAY / 10); // 120% starting price buffer
        clip.file("tail", 3600);
        clip.file("cusp", 4 * RAY / 10);
        clip.file("tip", 0);
        clip.file("chip", 0);
        clip.upchost();

        // Configure DssFlash
        flash.file("max", 1_000_000 * WAD);
    }

    function _assertFundamentalEquation() internal view {
        (uint256 Art, uint256 rate,,,) = vat.ilks(ILK);
        require(Art * rate + vat.vice() == vat.debt(), "Fundamental Equation of Dai violated");
    }

    /// @notice Test 1: Fuzzes Vat frob + fold + suck + heal and verifies Fundamental Equation of Dai
    function test_VatFundamentalEquation_Fuzz(uint64 drawRaw, uint32 rateDeltaRaw, uint64 suckRaw) public {
        uint256 draw = 200 * WAD + (uint256(drawRaw) % (1000 * WAD));
        uint256 rateDelta = uint256(rateDeltaRaw) % (RAY / 10); // up to +10% rate increase
        uint256 suckAmt = uint256(suckRaw) % (500 * WAD);

        address alice = address(0xA11CE);
        vat.slip(ILK, address(this), int256(10 * WAD));

        // Lock 10 ETH and draw `draw` DAI
        vat.frob(ILK, address(this), address(this), address(this), int256(10 * WAD), int256(draw));
        _assertFundamentalEquation();

        // Accrue stability fee via fold
        vat.fold(ILK, address(vow), int256(rateDelta));
        _assertFundamentalEquation();

        // Mint unbacked debt via suck, then heal half
        vat.suck(address(vow), address(this), suckAmt * RAY);
        _assertFundamentalEquation();

        // Move dai to vow and heal
        vat.move(address(this), address(vow), (suckAmt / 2) * RAY);
        // Only vow can heal its own sin; test healing self sin via another suck/heal
        vat.suck(address(this), address(this), (suckAmt / 2) * RAY);
        vat.heal((suckAmt / 2) * RAY);
        _assertFundamentalEquation();

        // Verify total Dai conservation across all active accounts
        uint256 sumDai = vat.dai(address(this)) + vat.dai(address(vow)) + vat.dai(alice);
        uint256 sumSin = vat.sin(address(this)) + vat.sin(address(vow)) + vat.sin(alice);
        require(sumDai == vat.debt(), "Sum(dai) != debt");
        require(sumSin == vat.vice(), "Sum(sin) != vice");
    }

    /// @notice Test 2: Fuzzes Dog.bark + partial & full Clipper.take verifying Dog.Dirt == active Clipper tabs
    function test_DogClipperLiquidationDirtParity_Fuzz(uint64 partialAmtRaw, uint16 timeElapsedRaw) public {
        address vaultOwner = address(this);
        vat.slip(ILK, vaultOwner, int256(5 * WAD));
        // Lock 5 ETH ($10,000 at $2,000/ETH -> max debt $6,666), draw 6,000 DAI
        vat.frob(ILK, vaultOwner, vaultOwner, vaultOwner, int256(5 * WAD), int256(6000 * WAD));
        _assertFundamentalEquation();

        // Price crashes from $2,000 to $1,500 -> vault is unsafe (5 * 1500 / 1.5 = 5000 < 6000)
        pip.setPrice(1500 * WAD);
        spotter.poke(ILK);

        // Liquidate via Dog.bark
        uint256 id = dog.bark(ILK, vaultOwner, address(0xBEEF));
        _assertFundamentalEquation();

        (,, uint256 hole, uint256 ilkDirt) = dog.ilks(ILK);
        (, uint256 saleTab, uint256 saleLot,,,) = clip.sales(id);
        require(dog.Dirt() == ilkDirt, "Dog.Dirt != ilk.dirt after bark");
        require(ilkDirt == saleTab, "ilk.dirt != Clipper sale.tab after bark");
        require(hole >= 0, "sanity");

        // Fund keeper with sufficient internal DAI to buy auction
        vat.suck(address(vow), address(this), 20_000 * RAD);
        vat.hope(address(clip));

        // Warp time within auction duration [1, 1800] seconds
        uint256 dt = 1 + (uint256(timeElapsedRaw) % 1800);
        vm.warp(block.timestamp + dt);

        // Attempt partial take of [1e17, 2e18] ETH
        uint256 partialAmt = (WAD / 10) + (uint256(partialAmtRaw) % (2 * WAD));
        clip.take(id, partialAmt, type(uint256).max, address(this), "");
        _assertFundamentalEquation();

        // Check Dog.Dirt == remaining Clipper sale.tab
        (,,, uint256 ilkDirtMid) = dog.ilks(ILK);
        (, uint256 saleTabMid, uint256 saleLotMid,,,) = clip.sales(id);
        require(dog.Dirt() == ilkDirtMid, "Dog.Dirt != ilk.dirt mid-auction");
        require(ilkDirtMid == saleTabMid, "ilk.dirt != sale.tab mid-auction");

        // Finish remaining auction if still active
        if (saleLotMid > 0 && saleTabMid > 0) {
            clip.take(id, saleLotMid, type(uint256).max, address(this), "");
        }

        // Verify auction fully closed and Dirt cleared to 0
        (,,, uint256 ilkDirtEnd) = dog.ilks(ILK);
        require(dog.Dirt() == 0, "Dog.Dirt must be 0 after full liquidation");
        require(ilkDirtEnd == 0, "ilk.dirt must be 0 after full liquidation");
        require(clip.count() == 0, "Clipper active count must be 0");
        _assertFundamentalEquation();
    }

    /// @notice Test 3: Verifies Clipper.take() blocks reentrancy during flash clipperCall
    function test_ClipperTakeReentrancyBlocked() public {
        vat.slip(ILK, address(this), int256(5 * WAD));
        vat.frob(ILK, address(this), address(this), address(this), int256(5 * WAD), int256(6000 * WAD));

        pip.setPrice(1500 * WAD);
        spotter.poke(ILK);
        uint256 id = dog.bark(ILK, address(this), address(0xBEEF));

        vat.suck(address(vow), address(this), 20_000 * RAD);
        vat.hope(address(clip));

        ReentrantClipperCallee callee = new ReentrantClipperCallee(clip);
        callee.setAttemptReenter(true);

        vm.expectRevert("Clipper/system-locked");
        clip.take(id, 1 * WAD, type(uint256).max, address(callee), abi.encode(id));
    }

    /// @notice Test 4: Fuzzes DssFlash ERC3156 flashLoan & vatDaiFlashLoan for strict supply/debt conservation
    function test_DssFlashSupplyAndDebtConservation_Fuzz(uint64 amtRaw) public {
        uint256 amount = 1 + (uint256(amtRaw) % (500_000 * WAD));
        FlashBorrowerMock borrower = new FlashBorrowerMock(flash, dai, vat);

        uint256 debtBefore = vat.debt();
        uint256 viceBefore = vat.vice();
        uint256 supplyBefore = dai.totalSupply();

        // 1. ERC-3156 ERC20 DAI Flash Loan
        bool ok = flash.flashLoan(borrower, address(dai), amount, "");
        require(ok, "flashLoan returned false");
        require(vat.debt() == debtBefore, "vat.debt mutated after flashLoan");
        require(vat.vice() == viceBefore, "vat.vice mutated after flashLoan");
        require(dai.totalSupply() == supplyBefore, "dai.totalSupply mutated after flashLoan");
        require(vat.sin(address(flash)) == 0, "flash sin non-zero");

        // 2. Internal Vat DAI Flash Loan (RAD)
        bool okVat = flash.vatDaiFlashLoan(borrower, amount * RAY, "");
        require(okVat, "vatDaiFlashLoan returned false");
        require(vat.debt() == debtBefore, "vat.debt mutated after vatDaiFlashLoan");
        require(vat.vice() == viceBefore, "vat.vice mutated after vatDaiFlashLoan");
        require(vat.sin(address(flash)) == 0, "flash sin non-zero after vatDaiFlashLoan");
        _assertFundamentalEquation();

        // 3. Reentrancy strictly blocked
        borrower.setAttemptReenter(true);
        vm.expectRevert("DssFlash/reentrancy-guard");
        flash.flashLoan(borrower, address(dai), 100 * WAD, "");
    }
}
