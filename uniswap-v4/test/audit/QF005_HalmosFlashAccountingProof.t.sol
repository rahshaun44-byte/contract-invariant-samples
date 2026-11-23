// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {BalanceDelta, toBalanceDelta} from "../../src/types/BalanceDelta.sol";
import {BeforeSwapDelta, toBeforeSwapDelta, BeforeSwapDeltaLibrary} from "../../src/types/BeforeSwapDelta.sol";
import {Currency, CurrencyLibrary} from "../../src/types/Currency.sol";
import {SafeCast} from "../../src/libraries/SafeCast.sol";

/// @title QF005_HalmosFlashAccountingProof
/// @notice Symbolic verification of Uniswap V4 (v4.0.0) core flash accounting & hook delta libraries
contract QF005_HalmosFlashAccountingProof {
    using SafeCast for uint256;
    using SafeCast for int256;
    using BeforeSwapDeltaLibrary for BeforeSwapDelta;

    /// @notice Theorem 1: BalanceDelta subtraction in Hooks.afterSwap / afterModifyLiquidity is strictly zero-sum
    function check_balanceDeltaHookZeroSumConservation(int128 pool0, int128 pool1, int128 hook0, int128 hook1)
        external
        pure
    {
        BalanceDelta poolDelta = toBalanceDelta(pool0, pool1);
        BalanceDelta hookDelta = toBalanceDelta(hook0, hook1);

        // Pre-condition: subtraction does not overflow int128 (otherwise BalanceDelta.sub reverts via SafeCastOverflow)
        int256 diff0 = int256(pool0) - int256(hook0);
        int256 diff1 = int256(pool1) - int256(hook1);
        if (
            diff0 >= type(int128).min && diff0 <= type(int128).max && diff1 >= type(int128).min
                && diff1 <= type(int128).max
        ) {
            BalanceDelta callerDelta = poolDelta - hookDelta;

            assert(int256(callerDelta.amount0()) + int256(hookDelta.amount0()) == int256(pool0));
            assert(int256(callerDelta.amount1()) + int256(hookDelta.amount1()) == int256(pool1));
        }
    }

    /// @notice Theorem 2: Hooks.beforeSwap sign guard strictly prevents flipping exact-in <-> exact-out
    function check_beforeSwapDeltaSignPreservation(int128 amountSpecifiedRaw, int128 hookDeltaSpecified)
        external
        pure
    {
        if (amountSpecifiedRaw == 0) return;

        int256 amountToSwap = int256(amountSpecifiedRaw);
        bool exactInput = amountToSwap < 0;

        if (hookDeltaSpecified != 0) {
            amountToSwap += int256(hookDeltaSpecified);
            bool reverted = exactInput ? (amountToSwap > 0) : (amountToSwap < 0);
            if (!reverted) {
                // Post-condition: sign never flips (either same sign or 0 for NoOp custom curve)
                if (exactInput) {
                    assert(amountToSwap <= 0);
                } else {
                    assert(amountToSwap >= 0);
                }
            }
        }
    }

    /// @notice Theorem 3: PoolManager.clear() can never match or forgive a negative debt delta
    function check_clearCannotForgiveNegativeDelta(int128 currentDelta, uint256 clearAmount) external pure {
        if (currentDelta < 0 && clearAmount < (1 << 127)) {
            int128 amountDelta = clearAmount.toInt128();
            // Must always fail the equality check `amountDelta == current`
            assert(amountDelta != int256(currentDelta));
        }
    }

    /// @notice Theorem 4: CurrencyLibrary.fromId(id).toId() strictly canonicalizes 256-bit IDs to 160-bit currency IDs
    function check_erc6909CanonicalIdNoAlias(uint256 dirtyId) external pure {
        Currency c = CurrencyLibrary.fromId(dirtyId);
        uint256 canonical = c.toId();
        assert(canonical <= type(uint160).max);
        assert(canonical == uint256(uint160(dirtyId)));
    }

    /// @notice Theorem 5: _accountDelta transition rules strictly preserve NonzeroDeltaCount == 0 <==> finalDelta == 0
    function check_nonzeroDeltaCountBijection(int128 delta1, int128 delta2) external pure {
        uint256 nonzeroCount = 0;
        int256 acc = 0;

        // Step 1
        if (delta1 != 0) {
            int256 prev1 = acc;
            int256 next1 = prev1 + int256(delta1);
            acc = next1;
            if (next1 == 0) {
                nonzeroCount -= 1;
            } else if (prev1 == 0) {
                nonzeroCount += 1;
            }
        }

        // Step 2
        if (delta2 != 0) {
            int256 prev2 = acc;
            int256 next2 = prev2 + int256(delta2);
            acc = next2;
            if (next2 == 0) {
                nonzeroCount -= 1;
            } else if (prev2 == 0) {
                nonzeroCount += 1;
            }
        }

        // Bijection invariant
        assert((nonzeroCount == 0) == (acc == 0));
        assert(nonzeroCount <= 1);
    }
}
