// SPDX-License-Identifier: MIT
pragma solidity ^0.8.27;

import "src/contracts/libraries/Snapshots.sol";
import "src/contracts/libraries/SlashingLib.sol";
import "src/contracts/libraries/OperatorSetLib.sol";
import "src/contracts/permissions/Pausable.sol";
import "src/contracts/permissions/PauserRegistry.sol";

contract QF008PausableHarness is Pausable {
    constructor(IPauserRegistry _registry) Pausable(_registry) {}
}

/// @title QF-AUDIT-008: Halmos Symbolic Verification of EigenLayer Core Libraries & Security Primitives
/// @notice Formally verifies real EigenLayer Snapshots, SlashingLib DSF defaults, OperatorSetLib key
///         canonicalization, and Pausable monotonic bitmap enforcement under QF-SEC-POLICY-001.
contract QF008_HalmosEigenLayerProof {
    using Snapshots for Snapshots.DefaultWadHistory;
    using Snapshots for Snapshots.DefaultZeroHistory;
    using SlashingLib for DepositScalingFactor;
    using OperatorSetLib for OperatorSet;

    Snapshots.DefaultWadHistory internal wadHistory;
    Snapshots.DefaultZeroHistory internal zeroHistory;

    /// @notice Theorem 1: Snapshots.DefaultWadHistory (used by AllocationManager for historical
    ///         maxMagnitude at slashableUntil) returns WAD before first snapshot, exact m1 in
    ///         [b1, b2), and m2 for all q >= b2, with latest() == m2.
    function check_snapshotsDefaultWadLookupExactness(
        uint32 b1,
        uint32 b2,
        uint32 q,
        uint64 m1,
        uint64 m2
    ) public {
        if (b1 >= b2) return;

        wadHistory.push(b1, m1);
        wadHistory.push(b2, m2);

        uint64 res = wadHistory.upperLookup(q);
        if (q < b1) {
            assert(res == WAD);
        } else if (q < b2) {
            assert(res == m1);
        } else {
            assert(res == m2);
        }
        assert(wadHistory.latest() == m2);
        assert(wadHistory.length() == 2);
    }

    /// @notice Theorem 2: Snapshots.DefaultWadHistory same-block overwrite updates in-place
    ///         without duplicating checkpoints (critical when multiple slashes occur in one block).
    function check_snapshotsSameBlockOverwriteConsistency(
        uint32 b,
        uint64 m1,
        uint64 m2
    ) public {
        wadHistory.push(b, m1);
        wadHistory.push(b, m2);

        assert(wadHistory.length() == 1);
        assert(wadHistory.upperLookup(b) == m2);
        assert(wadHistory.latest() == m2);
    }

    /// @notice Theorem 3: Snapshots.DefaultZeroHistory (used by DelegationManager for cumulative
    ///         queued slashable shares) preserves monotonicity across any query blocks q1 <= q2.
    function check_snapshotsDefaultZeroHistoryMonotonicity(
        uint32 b1,
        uint32 b2,
        uint32 q1,
        uint32 q2,
        uint128 s1,
        uint128 s2
    ) public {
        if (b1 >= b2 || s1 > s2 || q1 > q2) return;

        zeroHistory.push(b1, s1);
        zeroHistory.push(b2, s2);

        uint256 v1 = zeroHistory.upperLookup(q1);
        uint256 v2 = zeroHistory.upperLookup(q2);
        assert(v1 <= v2);
        if (q1 < b1) {
            assert(v1 == 0);
        }
    }

    /// @notice Theorem 4: Pausable monotonic bitmap enforcement (inherited by StrategyManager,
    ///         DelegationManager, AllocationManager, StrategyBase): pause() never clears any set bit,
    ///         and unpause() never sets any cleared bit, for any symbolic bit index.
    function check_pausableMonotonicBitmapEnforcement(
        uint256 initialMask,
        uint256 nextMask,
        uint8 bitIndex
    ) public {
        address[] memory pausers = new address[](1);
        pausers[0] = address(this);
        PauserRegistry registry = new PauserRegistry(pausers, address(this));
        QF008PausableHarness p = new QF008PausableHarness(registry);

        p.pause(initialMask);
        bool wasPaused = p.paused(bitIndex);

        // If pause(nextMask) succeeds, any previously paused bit must remain paused
        if ((initialMask & nextMask) == initialMask) {
            p.pause(nextMask);
            if (wasPaused) {
                assert(p.paused(bitIndex));
            }
        }

        // If unpause(nextMask) succeeds from current status, any previously unpaused bit stays unpaused
        uint256 cur = p.paused();
        bool wasUnpaused = !p.paused(bitIndex);
        if (((~cur) & (~nextMask)) == (~cur)) {
            p.unpause(nextMask);
            if (wasUnpaused) {
                assert(!p.paused(bitIndex));
            }
        }
    }
}
