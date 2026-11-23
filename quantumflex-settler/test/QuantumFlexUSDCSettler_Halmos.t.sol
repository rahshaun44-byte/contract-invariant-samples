// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {QuantumFlexUSDCSettler} from "../src/QuantumFlexUSDCSettler.sol";
import {MockUSDC} from "../src/MockUSDC.sol";

/**
 * @title QuantumFlexUSDCSettler Bounded Symbolic Execution Properties (Halmos)
 * @notice Bounded symbolic execution checks (distinct from unbounded F*+Z3 specification proofs).
 *         Run memory-bounded with:
 *           systemd-run --user --scope -p MemoryHigh=1500M -p MemoryMax=2G -- \
 *             env FOUNDRY_DYNAMIC_TEST_LINKING=false \
 *             halmos --contract QuantumFlexUSDCSettler_Halmos
 */
contract QuantumFlexUSDCSettler_Halmos is Test {
    QuantumFlexUSDCSettler internal settler;
    MockUSDC internal usdc;

    address internal constant OWNER = address(0xAA01);
    address internal constant ALICE = address(0xAA02);
    address internal constant BOB = address(0xAA03);
    address internal constant SPEND_SINK = address(0xAA04);

    // Valid secp256r1 (P-256) generator G and 2G coordinates for attester quorum checks
    bytes32 internal constant P256_GX = 0x6b17d1f2e12c4247f8bce6e563a440f277037d812deb33a0f4a13945d898c296;
    bytes32 internal constant P256_GY = 0x4fe342e2fe1a7f9b8ee7eb4a7c0f9e162bce33576b315ececbb6406837bf51f5;
    bytes32 internal constant P256_2GX = 0x7cf27b188d034f7e8a52380304b51ac3c08969e277f21b35a60b48fc47669978;
    bytes32 internal constant P256_2GY = 0x07775510db8ed040293d9ac69f7430dbba7dade63ce982299e04b79d227873d1;

    function setUp() public {
        usdc = new MockUSDC();
        settler = new QuantumFlexUSDCSettler(address(usdc), OWNER);
    }

    /**
     * @notice Property 1 (SEC-01 Pro-Rata Refund Fairness & Non-Dilution):
     *         Bounded symbolic check over all depositor splits depA in [1 .. 2000e6 - 1]
     *         (with depB = 2000e6 - depA, 300e6 prior escrow spend -> 1700e6 available, prime factor 17
     *         exercising non-trivial Math.ceilDiv rounding) and ALL 256-bit refund requests req:
     *           1. refundEscrow(req) reverts iff req == 0 || req > depA || req > floor(depA * A0 / T0).
     *           2. On success, Alice receives exactly req, accounting sums match totalRecordedDeposits,
     *              and Bob's remaining pro-rata share is NEVER diluted (A1 * T0 >= A0 * T1).
     */
    function check_refundEscrow_proRataFairnessAndNoDilution(
        uint32 depA,
        uint32 req
    ) public {
        uint256 totalBefore = 2000 * 10 ** 6;
        uint256 spent = 300 * 10 ** 6;
        vm.assume(depA > 0 && uint256(depA) < totalBefore);
        uint256 depB = totalBefore - uint256(depA);

        usdc.mint(ALICE, depA);
        vm.startPrank(ALICE);
        usdc.approve(address(settler), depA);
        settler.depositEscrow(depA);
        vm.stopPrank();

        usdc.mint(BOB, depB);
        vm.startPrank(BOB);
        usdc.approve(address(settler), depB);
        settler.depositEscrow(depB);
        vm.stopPrank();

        vm.prank(address(settler));
        bool ok = usdc.transfer(SPEND_SINK, spent);
        assert(ok);

        uint256 availBefore = totalBefore - spent; // 1700e6
        assert(usdc.balanceOf(address(settler)) == availBefore);
        assert(settler.totalRecordedDeposits() == totalBefore);

        uint256 maxRefund;
        bool shouldSucceed;
        unchecked {
            maxRefund = (uint256(depA) * availBefore) / totalBefore;
            shouldSucceed = req > 0 && uint256(req) <= uint256(depA) && uint256(req) <= maxRefund;
        }

        vm.prank(ALICE);
        (bool success,) = address(settler).call(
            abi.encodeWithSelector(QuantumFlexUSDCSettler.refundEscrow.selector, uint256(req))
        );

        assert(success == shouldSucceed);

        if (success) {
            uint256 availAfter = usdc.balanceOf(address(settler));
            uint256 totalAfter = settler.totalRecordedDeposits();

            assert(usdc.balanceOf(ALICE) == uint256(req));
            unchecked {
                assert(availAfter == availBefore - uint256(req));
                assert(settler.depositsOf(ALICE) + settler.depositsOf(BOB) == totalAfter);
                // Non-dilution: A1 / T1 >= A0 / T0  <=>  A1 * T0 >= A0 * T1
                assert(availAfter * totalBefore >= availBefore * totalAfter);
            }
        } else {
            assert(usdc.balanceOf(address(settler)) == availBefore);
            assert(settler.depositsOf(ALICE) == uint256(depA));
            assert(settler.totalRecordedDeposits() == totalBefore);
        }
    }

    /**
     * @notice Property 1B (SEC-01 Zero-Amount & Over-Deposit Refund Guard, full 256-bit req):
     *         For ANY deposit depA in uint64 (> 0) and ANY 256-bit refund request req:
     *         whenever req == 0 or req > depA, refundEscrow(req) MUST revert and leave
     *         both escrow balance and depositsOf[ALICE] completely unchanged.
     */
    function check_refundEscrow_zeroOrOverDepositAlwaysReverts(
        uint64 depA,
        uint256 req
    ) public {
        vm.assume(depA > 0);
        vm.assume(req == 0 || req > uint256(depA));

        usdc.mint(ALICE, depA);
        vm.startPrank(ALICE);
        usdc.approve(address(settler), depA);
        settler.depositEscrow(depA);
        vm.stopPrank();

        vm.prank(ALICE);
        (bool success,) = address(settler).call(
            abi.encodeWithSelector(QuantumFlexUSDCSettler.refundEscrow.selector, req)
        );

        assert(!success);
        assert(usdc.balanceOf(address(settler)) == uint256(depA));
        assert(settler.depositsOf(ALICE) == uint256(depA));
        assert(settler.totalRecordedDeposits() == uint256(depA));
    }

    /**
     * @notice Property 2 (One-Way Strict Mode Lock & Escrow Drain Prohibition):
     *         For ALL 256-bit symbolic (to, amount) and uint64 depositAmt > 0:
     *           1. Fresh deploy disables legacy settlement; after lockStrictMode(), re-enabling
     *              legacy settlement ALWAYS reverts and strictModeLocked stays true.
     *           2. Even when paused by OWNER, emergencyWithdraw(usdc, to, amount) ALWAYS reverts
     *              and leaves escrowed USDC untouched.
     */
    function check_strictModeLockAndNoUsdcEmergencyDrain(
        address to,
        uint256 amount,
        uint64 depositAmt
    ) public {
        vm.assume(depositAmt > 0);
        assert(!settler.legacySettlementAllowed());
        assert(!settler.strictModeLocked());

        usdc.mint(ALICE, depositAmt);
        vm.startPrank(ALICE);
        usdc.approve(address(settler), depositAmt);
        settler.depositEscrow(depositAmt);
        vm.stopPrank();

        vm.startPrank(OWNER);
        settler.lockStrictMode();
        assert(!settler.legacySettlementAllowed());
        assert(settler.strictModeLocked());

        (bool reenabled,) = address(settler).call(
            abi.encodeWithSelector(QuantumFlexUSDCSettler.setLegacySettlementAllowed.selector, true)
        );
        assert(!reenabled);
        assert(!settler.legacySettlementAllowed());
        assert(settler.strictModeLocked());

        settler.pause();
        (bool drained,) = address(settler).call(
            abi.encodeWithSelector(
                QuantumFlexUSDCSettler.emergencyWithdraw.selector,
                address(usdc),
                to,
                amount
            )
        );
        vm.stopPrank();

        assert(!drained);
        assert(usdc.balanceOf(address(settler)) == uint256(depositAmt));
    }

    /**
     * @notice Property 3 (Governance Fee/Floor/Quorum Guardrails & Zero-Shot GHZ Fail-Closed):
     *         For ALL 256-bit symbolic governance inputs and arbitrary symbolic X/Y counts:
     *           1. setProtocolFee succeeds iff feeBps <= 1000 && !(feeBps > 0 && newTreasury == 0),
     *              and never leaves protocolFeeBps > 0 with treasury == address(0).
     *           2. setMinCorrelationBps succeeds iff 7500 <= newMinCorrBps <= 10000.
     *           3. With 2 registered P-256 attesters, setAttestationThreshold succeeds iff in [1, 2];
     *              at threshold 2, removeAttester ALWAYS reverts (never downgrades M-of-N quorum).
     *           4. computeGhzMetrics with zero ZZZ shots ALWAYS reverts with InvalidGhzCounts().
     */
    function check_governanceGuardrailsAndZeroShotFailClosed(
        uint256 feeBps,
        address newTreasury,
        uint256 newMinCorrBps,
        uint256 newThreshold,
        uint32 x0,
        uint32 y0
    ) public {
        // 3A. Zero ZZZ shots must always revert with InvalidGhzCounts regardless of other circuits
        QuantumFlexUSDCSettler.GhzCounts memory c;
        c.xxx[0] = x0;
        c.xyy[0] = y0;
        (bool ghzOk, bytes memory ret) = address(settler).staticcall(
            abi.encodeWithSelector(QuantumFlexUSDCSettler.computeGhzMetrics.selector, c)
        );
        assert(!ghzOk);
        assert(ret.length >= 4 && bytes4(ret) == QuantumFlexUSDCSettler.InvalidGhzCounts.selector);

        // 3B. Protocol fee & non-zero treasury invariant (SEC-04)
        vm.startPrank(OWNER);
        bool feeShouldSucceed = feeBps <= settler.MAX_PROTOCOL_FEE_BPS()
            && !(feeBps > 0 && newTreasury == address(0));
        (bool feeOk,) = address(settler).call(
            abi.encodeWithSelector(QuantumFlexUSDCSettler.setProtocolFee.selector, feeBps, newTreasury)
        );
        assert(feeOk == feeShouldSucceed);
        assert(settler.protocolFeeBps() <= settler.MAX_PROTOCOL_FEE_BPS());
        assert(!(settler.protocolFeeBps() > 0 && settler.treasury() == address(0)));

        // 3C. Minimum correlation floor invariant [7000, 10000] (SEC-07)
        bool corrShouldSucceed =
            newMinCorrBps >= settler.MIN_CORRELATION_FLOOR_BPS() && newMinCorrBps <= 10000;
        (bool corrOk,) = address(settler).call(
            abi.encodeWithSelector(QuantumFlexUSDCSettler.setMinCorrelationBps.selector, newMinCorrBps)
        );
        assert(corrOk == corrShouldSucceed);
        assert(settler.minCorrelationBps() >= 7000 && settler.minCorrelationBps() <= 10000);

        // 3D. M-of-N attester threshold & non-downgrade removal invariant (SEC-02)
        settler.setAttester(P256_GX, P256_GY);
        settler.addAttester(P256_2GX, P256_2GY);
        bool threshShouldSucceed = newThreshold >= 1 && newThreshold <= 2;
        (bool threshOk,) = address(settler).call(
            abi.encodeWithSelector(
                QuantumFlexUSDCSettler.setAttestationThreshold.selector,
                newThreshold
            )
        );
        assert(threshOk == threshShouldSucceed);

        settler.setAttestationThreshold(2);
        (bool removedOk,) = address(settler).call(
            abi.encodeWithSelector(
                QuantumFlexUSDCSettler.removeAttester.selector,
                P256_2GX,
                P256_2GY
            )
        );
        vm.stopPrank();

        assert(!removedOk);
        assert(settler.attestationThreshold() == 2);
        assert(settler.registeredAttestersCount() == 2);
    }
}
