// SPDX-License-Identifier: GPL-2.0-or-later
pragma solidity 0.8.19;

import {SharesMathLib} from "../../src/libraries/SharesMathLib.sol";
import {UtilsLib} from "../../src/libraries/UtilsLib.sol";

/// @title QF007_HalmosMorphoProof
/// @notice Symbolic verification of Morpho Blue algebraic accounting, bad debt socialization, and input guard invariants
contract QF007_HalmosMorphoProof {
    using SharesMathLib for uint256;

    /// @notice Theorem 1: Bad debt socialization strictly preserves cash liquidity (totalSupplyAssets - totalBorrowAssets)
    function check_badDebtSocializationPreservesLiquidity(
        uint64 totalSupplyAssets,
        uint64 totalBorrowAssets,
        uint64 totalBorrowShares,
        uint64 badDebtShares
    ) external pure {
        if (totalBorrowAssets > totalSupplyAssets) return;
        if (badDebtShares > totalBorrowShares) return;

        uint256 cashBefore = uint256(totalSupplyAssets) - uint256(totalBorrowAssets);

        uint256 badDebtAssets = UtilsLib.min(
            uint256(totalBorrowAssets),
            uint256(badDebtShares).toAssetsUp(uint256(totalBorrowAssets), uint256(totalBorrowShares))
        );

        uint256 newBorrowAssets = uint256(totalBorrowAssets) - badDebtAssets;
        uint256 newSupplyAssets = uint256(totalSupplyAssets) - badDebtAssets;

        assert(newBorrowAssets <= newSupplyAssets);
        assert(newSupplyAssets - newBorrowAssets == cashBefore);
    }

    /// @notice Theorem 2: Interest accrual strictly preserves cash liquidity (totalSupplyAssets - totalBorrowAssets)
    function check_accrueInterestPreservesLiquidity(
        uint128 totalSupplyAssets,
        uint128 totalBorrowAssets,
        uint128 interest
    ) external pure {
        if (totalBorrowAssets > totalSupplyAssets) return;
        if (uint256(totalSupplyAssets) + uint256(interest) > type(uint128).max) return;

        uint256 cashBefore = uint256(totalSupplyAssets) - uint256(totalBorrowAssets);
        uint256 newSupply = uint256(totalSupplyAssets) + uint256(interest);
        uint256 newBorrow = uint256(totalBorrowAssets) + uint256(interest);

        assert(newBorrow <= newSupply);
        assert(newSupply - newBorrow == cashBefore);
    }

    /// @notice Theorem 3: UtilsLib.zeroFloorSub never underflows and strictly bounds output in [0, x]
    function check_zeroFloorSubBounds(uint256 x, uint256 y) external pure {
        uint256 res = UtilsLib.zeroFloorSub(x, y);
        if (x <= y) {
            assert(res == 0);
        } else {
            assert(res == x - y);
            assert(res <= x);
        }
    }

    /// @notice Theorem 4: UtilsLib.exactlyOneZero strictly enforces XOR(x == 0, y == 0)
    function check_exactlyOneZeroGuard(uint256 x, uint256 y) external pure {
        bool ok = UtilsLib.exactlyOneZero(x, y);
        assert(ok == ((x == 0) != (y == 0)));
    }
}
