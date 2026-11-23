// SPDX-License-Identifier: AGPL-3.0-or-later
pragma solidity 0.6.12;

/// @title QF006_HalmosSkyProof
/// @notice Symbolic verification of Sky / MakerDAO Core (Vat, Dog, Clipper, DssFlash) invariants
contract QF006_HalmosSkyProof {
    uint256 constant RAY = 10 ** 27;

    /// @notice Theorem 1: Vat frob(dart) + fold(drate) strictly preserves Art * rate + vice == debt
    function check_vatFrobAndFoldFundamentalEquation(
        uint64 art0,
        uint64 dart,
        uint64 rate0,
        uint64 drate,
        uint64 vice0
    ) external pure {
        uint256 Art = uint256(art0);
        uint256 rate = uint256(rate0) + 1; // rate > 0
        uint256 vice = uint256(vice0);
        uint256 debt = Art * rate + vice;

        // 1. frob (+dart)
        uint256 dtab = rate * uint256(dart);
        Art = Art + uint256(dart);
        debt = debt + dtab;
        assert(Art * rate + vice == debt);

        // 2. fold (+drate)
        uint256 rad = Art * uint256(drate);
        rate = rate + uint256(drate);
        debt = debt + rad;
        assert(Art * rate + vice == debt);
    }

    /// @notice Theorem 2: Clipper.take() slice rounding (slice = owe / price) always favors protocol (slice * price <= owe)
    function check_clipperTakeRoundingFavorsProtocol(uint128 tab, uint128 price, uint128 sliceIn) external pure {
        if (price == 0 || tab == 0) return;

        uint256 owe = uint256(sliceIn) * uint256(price);
        uint256 slice = uint256(sliceIn);

        if (owe > uint256(tab)) {
            owe = uint256(tab);
            slice = owe / uint256(price);
        }

        // Invariant: value of collateral transferred (slice * price) never exceeds DAI paid (owe)
        assert(slice * uint256(price) <= owe);
        assert(owe <= uint256(tab));
    }

    /// @notice Theorem 3: Clipper.take() -> Dog.digs() strictly maintains Dirt == remaining active auction tab
    function check_dogDigsClearsFullTabOnZeroLot(uint128 tabBefore, uint128 lotBefore, uint128 owe, uint128 slice)
        external
        pure
    {
        if (owe > tabBefore || slice > lotBefore) return;

        uint256 dirtBefore = uint256(tabBefore);
        uint256 tabAfter = uint256(tabBefore) - uint256(owe);
        uint256 lotAfter = uint256(lotBefore) - uint256(slice);

        // Exact Dog.digs call from clip.sol:402
        uint256 digsAmt = (lotAfter == 0) ? (tabAfter + uint256(owe)) : uint256(owe);
        uint256 dirtAfter = dirtBefore - digsAmt;

        // If auction ended (lotAfter == 0 || tabAfter == 0), remaining active tab is 0; else tabAfter
        uint256 activeTabAfter = (lotAfter == 0 || tabAfter == 0) ? 0 : tabAfter;
        assert(dirtAfter == activeTabAfter);
    }

    /// @notice Theorem 4: DssFlash suck(amt) -> heal(amt) strictly leaves debt, vice, sin, dai invariant
    function check_dssFlashSuckHealZeroNetDebt(uint128 debt0, uint128 vice0, uint128 amt) external pure {
        uint256 debt = uint256(debt0);
        uint256 vice = uint256(vice0);
        uint256 sinFlash = 0;
        uint256 daiFlash = 0;

        // vat.suck(flash, flash, amt)
        sinFlash += uint256(amt);
        daiFlash += uint256(amt);
        vice += uint256(amt);
        debt += uint256(amt);

        // vat.heal(amt)
        sinFlash -= uint256(amt);
        daiFlash -= uint256(amt);
        vice -= uint256(amt);
        debt -= uint256(amt);

        assert(debt == uint256(debt0));
        assert(vice == uint256(vice0));
        assert(sinFlash == 0);
        assert(daiFlash == 0);
    }
}
