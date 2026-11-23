// SPDX-License-Identifier: MIT
pragma solidity ^0.8.27;

import "forge-std/Test.sol";
import "@openzeppelin/contracts/proxy/transparent/ProxyAdmin.sol";
import "@openzeppelin/contracts/proxy/transparent/TransparentUpgradeableProxy.sol";
import "@openzeppelin/contracts/token/ERC20/ERC20.sol";

import "src/contracts/core/StrategyManager.sol";
import "src/contracts/core/DelegationManager.sol";
import "src/contracts/core/AllocationManager.sol";
import "src/contracts/core/AllocationManagerView.sol";
import "src/contracts/strategies/StrategyBase.sol";
import "src/contracts/permissions/PauserRegistry.sol";
import "src/contracts/permissions/PermissionController.sol";
import "src/contracts/libraries/SlashingLib.sol";
contract EmptyContract {}

contract QF008MockERC20 is ERC20 {
    constructor() ERC20("QF008 Token", "QF8") {}

    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }
}

/// @notice Minimal non-beacon-chain stub returning 0 native ETH pod shares so DelegationManager
///         can run unmocked ERC20 strategy flows without deploying a BeaconChain fork.
contract QF008ZeroEigenPodManager {
    function stakerDepositShares(address, IStrategy) external pure returns (uint256) {
        return 0;
    }

    function beaconChainSlashingFactor(address) external pure returns (uint64) {
        return WAD;
    }
}

/// @notice Minimal AVS registrar implementing registerOperator/deregisterOperator callbacks.
contract QF008MockAVSRegistrar {
    function registerOperator(address, address, uint32[] calldata, bytes calldata) external {}
    function deregisterOperator(address, address, uint32[] calldata) external {}
    function supportsAVS(address) external pure returns (bool) {
        return true;
    }
}

/// @title QF-AUDIT-008: EigenLayer Core Restaking, Delegation & Slashing Accounting Audit
/// @notice Live-contract Foundry integration and fuzz suite under QF-SEC-POLICY-001 (local-only).
contract QF008_EigenLayerCoreAudit is Test {
    uint32 internal constant MIN_WITHDRAWAL_DELAY = 10;
    uint32 internal constant DEALLOCATION_DELAY = 10;
    uint32 internal constant ALLOCATION_CONFIG_DELAY = 2;
    uint64 internal constant WAD_64 = 1e18;

    ProxyAdmin internal proxyAdmin;
    PauserRegistry internal pauserRegistry;
    PermissionController internal permissionController;
    StrategyManager internal strategyManager;
    DelegationManager internal delegationManager;
    IAllocationManager internal allocationManager;
    StrategyBase internal strategy;
    QF008MockERC20 internal token;
    QF008ZeroEigenPodManager internal zeroPodManager;

    address internal owner = address(0xA11CE);
    address internal pauser = address(0xB0B);
    address internal unpauser = address(0xCA11);
    address internal operator = address(0x09E4);
    address internal staker1 = address(0x57A1);
    address internal staker2 = address(0x57A2);
    address internal avs;
    address internal redistributionRecipient = address(0x4ED1);

    function setUp() public {
        avs = address(new QF008MockAVSRegistrar());
        proxyAdmin = new ProxyAdmin();

        address[] memory pausers = new address[](1);
        pausers[0] = pauser;
        pauserRegistry = new PauserRegistry(pausers, unpauser);

        EmptyContract empty = new EmptyContract();
        zeroPodManager = new QF008ZeroEigenPodManager();

        // Deploy proxies first so immutable cross-references resolve cleanly
        TransparentUpgradeableProxy permProxy =
            new TransparentUpgradeableProxy(address(empty), address(proxyAdmin), "");
        TransparentUpgradeableProxy smProxy =
            new TransparentUpgradeableProxy(address(empty), address(proxyAdmin), "");
        TransparentUpgradeableProxy dmProxy =
            new TransparentUpgradeableProxy(address(empty), address(proxyAdmin), "");
        TransparentUpgradeableProxy amProxy =
            new TransparentUpgradeableProxy(address(empty), address(proxyAdmin), "");
        TransparentUpgradeableProxy stratProxy =
            new TransparentUpgradeableProxy(address(empty), address(proxyAdmin), "");

        permissionController = PermissionController(address(permProxy));
        strategyManager = StrategyManager(address(smProxy));
        delegationManager = DelegationManager(address(dmProxy));
        allocationManager = IAllocationManager(address(amProxy));
        strategy = StrategyBase(address(stratProxy));

        // Deploy real implementations
        PermissionController permImpl = new PermissionController();
        proxyAdmin.upgrade(ITransparentUpgradeableProxy(address(permProxy)), address(permImpl));

        AllocationManagerView amView = new AllocationManagerView(
            delegationManager,
            IStrategy(address(0xdead)),
            DEALLOCATION_DELAY,
            ALLOCATION_CONFIG_DELAY
        );

        AllocationManager amImpl = new AllocationManager(
            amView,
            delegationManager,
            IStrategy(address(0xdead)),
            pauserRegistry,
            permissionController,
            DEALLOCATION_DELAY,
            ALLOCATION_CONFIG_DELAY
        );

        DelegationManager dmImpl = new DelegationManager(
            strategyManager,
            IEigenPodManager(address(zeroPodManager)),
            allocationManager,
            pauserRegistry,
            permissionController,
            MIN_WITHDRAWAL_DELAY,
            "1.0.0"
        );

        StrategyManager smImpl = new StrategyManager(
            allocationManager,
            delegationManager,
            pauserRegistry,
            "1.0.0"
        );

        StrategyBase stratImpl = new StrategyBase(strategyManager, pauserRegistry);

        token = new QF008MockERC20();

        // Upgrade and initialize real core contracts
        proxyAdmin.upgradeAndCall(
            ITransparentUpgradeableProxy(address(amProxy)),
            address(amImpl),
            abi.encodeCall(AllocationManager.initialize, (0))
        );
        proxyAdmin.upgradeAndCall(
            ITransparentUpgradeableProxy(address(dmProxy)),
            address(dmImpl),
            abi.encodeCall(DelegationManager.initialize, (0))
        );
        proxyAdmin.upgradeAndCall(
            ITransparentUpgradeableProxy(address(smProxy)),
            address(smImpl),
            abi.encodeCall(StrategyManager.initialize, (owner, owner, 0))
        );
        proxyAdmin.upgradeAndCall(
            ITransparentUpgradeableProxy(address(stratProxy)),
            address(stratImpl),
            abi.encodeCall(StrategyBase.initialize, (token))
        );

        // Whitelist strategy for deposits
        IStrategy[] memory strats = new IStrategy[](1);
        strats[0] = strategy;
        vm.prank(owner);
        strategyManager.addStrategiesToDepositWhitelist(strats);

        // Register AVS metadata URI so it can create operator sets
        vm.prank(avs);
        allocationManager.updateAVSMetadataURI(avs, "ipfs://qf-audit-008-avs");

        // Advance past initial block 1
        vm.roll(100);
    }

    function _deposit(address staker, uint256 amount) internal returns (uint256 shares) {
        token.mint(staker, amount);
        vm.startPrank(staker);
        token.approve(address(strategyManager), amount);
        shares = strategyManager.depositIntoStrategy(strategy, token, amount);
        vm.stopPrank();
    }

    function _setupOperatorAndAVS(uint32 opSetId, uint64 initMagnitude, bool redistributing) internal {
        // Register operator with allocation delay = 1
        vm.prank(operator);
        delegationManager.registerAsOperator(address(0), 1, "");
        vm.roll(block.number + ALLOCATION_CONFIG_DELAY + 1);

        // Create AVS operator set
        IStrategy[] memory strats = new IStrategy[](1);
        strats[0] = strategy;

        if (redistributing) {
            IAllocationManagerTypes.CreateSetParams[] memory params =
                new IAllocationManagerTypes.CreateSetParams[](1);
            params[0] = IAllocationManagerTypes.CreateSetParams({
                operatorSetId: opSetId,
                strategies: strats
            });
            address[] memory recipients = new address[](1);
            recipients[0] = redistributionRecipient;
            vm.prank(avs);
            allocationManager.createRedistributingOperatorSets(avs, params, recipients);
        } else {
            IAllocationManagerTypes.CreateSetParams[] memory params =
                new IAllocationManagerTypes.CreateSetParams[](1);
            params[0] = IAllocationManagerTypes.CreateSetParams({
                operatorSetId: opSetId,
                strategies: strats
            });
            vm.prank(avs);
            allocationManager.createOperatorSets(avs, params);
        }

        // Register operator to AVS operator set
        uint32[] memory setIds = new uint32[](1);
        setIds[0] = opSetId;
        vm.prank(operator);
        allocationManager.registerForOperatorSets(
            operator,
            IAllocationManagerTypes.RegisterParams({avs: avs, operatorSetIds: setIds, data: ""})
        );

        if (initMagnitude > 0) {
            uint64[] memory mags = new uint64[](1);
            mags[0] = initMagnitude;
            IAllocationManagerTypes.AllocateParams[] memory allocParams =
                new IAllocationManagerTypes.AllocateParams[](1);
            allocParams[0] = IAllocationManagerTypes.AllocateParams({
                operatorSet: OperatorSet({avs: avs, id: opSetId}),
                strategies: strats,
                newMagnitudes: mags
            });
            vm.prank(operator);
            allocationManager.modifyAllocations(operator, allocParams);
            vm.roll(block.number + 2);
        }
    }

    function _delegate(address staker) internal {
        ISignatureUtilsMixinTypes.SignatureWithExpiry memory emptySig;
        vm.prank(staker);
        delegationManager.delegateTo(operator, emptySig, bytes32(0));
    }

    function _queueWithdrawal(address staker, uint256 depositShares)
        internal
        returns (IDelegationManagerTypes.Withdrawal memory w)
    {
        IStrategy[] memory strats = new IStrategy[](1);
        strats[0] = strategy;
        uint256[] memory shares = new uint256[](1);
        shares[0] = depositShares;

        IDelegationManagerTypes.QueuedWithdrawalParams[] memory params =
            new IDelegationManagerTypes.QueuedWithdrawalParams[](1);
        params[0] = IDelegationManagerTypes.QueuedWithdrawalParams({
            strategies: strats,
            depositShares: shares,
            __deprecated_withdrawer: staker
        });

        vm.prank(staker);
        bytes32[] memory roots = delegationManager.queueWithdrawals(params);
        (w, ) = delegationManager.getQueuedWithdrawal(roots[0]);
    }

    function _completeWithdrawal(address staker, IDelegationManagerTypes.Withdrawal memory w) internal {
        IERC20[] memory tokens = new IERC20[](1);
        tokens[0] = token;
        vm.prank(staker);
        delegationManager.completeQueuedWithdrawal(w, tokens, true);
    }

    /// @notice Test 1: StrategyBase deposit/withdrawal round-trip & donation resistance.
    function test_StrategyBaseRoundTripAndDonationResistance_Fuzz(
        uint96 rawDeposit1,
        uint96 rawDonation,
        uint96 rawDeposit2
    ) public {
        uint256 dep1 = bound(rawDeposit1, 1e6, 1e24);
        uint256 donation = bound(rawDonation, 0, 1e20);
        uint256 dep2 = bound(rawDeposit2, 1e6, 1e24);

        uint256 shares1 = _deposit(staker1, dep1);
        assertEq(strategy.totalShares(), shares1, "totalShares mismatch after dep1");
        assertEq(strategyManager.stakerDepositShares(staker1, strategy), shares1);

        // Simulate direct token donation into strategy to attempt share inflation
        if (donation > 0) {
            token.mint(address(strategy), donation);
        }

        // Check whether massive donation would truncate staker2's shares to 0
        uint256 expectedShares2 = strategy.underlyingToSharesView(dep2);
        if (expectedShares2 == 0) {
            token.mint(staker2, dep2);
            vm.startPrank(staker2);
            token.approve(address(strategyManager), dep2);
            vm.expectRevert(abi.encodeWithSignature("NewSharesZero()"));
            strategyManager.depositIntoStrategy(strategy, token, dep2);
            vm.stopPrank();
            return;
        }

        uint256 shares2 = _deposit(staker2, dep2);
        assertEq(strategy.totalShares(), shares1 + shares2, "totalShares mismatch after dep2");

        // Both stakers queue and complete full withdrawals
        IDelegationManagerTypes.Withdrawal memory w1 = _queueWithdrawal(staker1, shares1);
        IDelegationManagerTypes.Withdrawal memory w2 = _queueWithdrawal(staker2, shares2);

        vm.roll(block.number + MIN_WITHDRAWAL_DELAY + 1);

        _completeWithdrawal(staker1, w1);
        _completeWithdrawal(staker2, w2);

        uint256 out1 = token.balanceOf(staker1);
        uint256 out2 = token.balanceOf(staker2);

        // Conservation: total withdrawn cannot exceed total deposited + donated
        assertLe(out1 + out2, dep1 + dep2 + donation, "Strategy over-withdrew underlying");
        // No free profit for late depositor staker2
        assertLe(out2, dep2, "Late depositor extracted profit from virtual-offset strategy");
        // Zero remaining shares and strategy remains solvent
        assertEq(strategy.totalShares(), 0, "Residual totalShares after full exit");
    }

    function _slash(uint32 opSetId, uint256 slashWad) internal returns (uint256 slashId) {
        IStrategy[] memory strats = new IStrategy[](1);
        strats[0] = strategy;
        uint256[] memory wads = new uint256[](1);
        wads[0] = slashWad;

        vm.prank(avs);
        (slashId, ) = allocationManager.slashOperator(
            avs,
            IAllocationManagerTypes.SlashingParams({
                operator: operator,
                operatorSetId: opSetId,
                strategies: strats,
                wadsToSlash: wads,
                description: "QF-AUDIT-008 fuzz slash"
            })
        );
    }

    function _rollPastWithdrawalAndSlashResolution(uint32 opSetId, uint256 slashId) internal {
        uint32 resBlock = strategyManager.getSlashResolutionBlock(OperatorSet({avs: avs, id: opSetId}), slashId);
        uint256 targetBlock = block.number + MIN_WITHDRAWAL_DELAY + 2;
        if (resBlock + 1 > targetBlock) {
            targetBlock = resBlock + 1;
        }
        vm.roll(targetBlock);
    }

    /// @notice Test 2: Full Delegation, Active + Queued Slashing, and Redistribution/Burn Solvency.
    function test_DelegationSlashingAndWithdrawalQueueSolvency_Fuzz(
        uint96 rawAmt1,
        uint96 rawAmt2,
        uint64 rawSlashWad
    ) public {
        uint256 amt1 = bound(rawAmt1, 1e12, 1e24);
        uint256 amt2 = bound(rawAmt2, 1e12, 1e24);
        uint256 slashWad = bound(rawSlashWad, 1e14, 9e17); // 0.01% to 90%

        _setupOperatorAndAVS(0, WAD_64, true);

        uint256 shares1 = _deposit(staker1, amt1);
        uint256 shares2 = _deposit(staker2, amt2);
        _delegate(staker1);
        _delegate(staker2);

        assertEq(
            delegationManager.operatorShares(operator, strategy),
            shares1 + shares2,
            "Operator shares must equal sum of delegated staker shares"
        );

        // staker1 queues withdrawal -> enters slashable queue
        IDelegationManagerTypes.Withdrawal memory w1 = _queueWithdrawal(staker1, shares1);
        assertEq(
            delegationManager.operatorShares(operator, strategy),
            shares2,
            "Operator active shares must drop by staker1 shares on queue"
        );

        // AVS slashes operator while staker1 is in the withdrawal queue and staker2 is active
        uint256 slashId = _slash(0, slashWad);

        // staker2 queues withdrawal after slash
        IDelegationManagerTypes.Withdrawal memory w2 = _queueWithdrawal(staker2, shares2);

        _rollPastWithdrawalAndSlashResolution(0, slashId);

        // Complete both staker withdrawals AND clear redistributable slashed shares
        _completeWithdrawal(staker1, w1);
        _completeWithdrawal(staker2, w2);

        uint256[] memory redistributed =
            strategyManager.clearBurnOrRedistributableShares(OperatorSet({avs: avs, id: 0}), slashId);

        uint256 totalOut =
            token.balanceOf(staker1) + token.balanceOf(staker2) + token.balanceOf(redistributionRecipient);
        assertEq(redistributed[0], token.balanceOf(redistributionRecipient), "Redistributed return value mismatch");
        assertLe(
            totalOut,
            amt1 + amt2,
            "CRITICAL: Total withdrawals + slashed redistribution exceeded deposits"
        );
        // Remaining strategy balance must cover any rounding dust shares
        assertGe(
            token.balanceOf(address(strategy)),
            strategy.sharesToUnderlyingView(strategy.totalShares()),
            "Strategy insolvent against residual shares"
        );
    }

    /// @notice Test 3: Post-slash DepositScalingFactor (DSF) forgiveness and multi-deposit parity.
    function test_PostSlashNewDepositorForgivenessAndDSF_Fuzz(
        uint96 rawAmt1,
        uint64 rawSlashWad,
        uint96 rawAmt2
    ) public {
        uint256 amt1 = bound(rawAmt1, 1e14, 1e24);
        uint256 slashWad = bound(rawSlashWad, 1e15, 8e17);
        uint256 amt2 = bound(rawAmt2, 1e14, 1e24);

        _setupOperatorAndAVS(0, WAD_64, true);

        uint256 shares1 = _deposit(staker1, amt1);
        _delegate(staker1);

        // Slash operator before staker2 delegates
        uint256 slashId = _slash(0, slashWad);

        // staker2 deposits and delegates AFTER the slash
        uint256 shares2 = _deposit(staker2, amt2);
        _delegate(staker2);

        // Check staker2 withdrawable shares are NOT penalized beyond WAD rounding precision (<= 1e-15 rel)
        // and NEVER inflated above deposited shares
        {
            IStrategy[] memory strats = new IStrategy[](1);
            strats[0] = strategy;
            (uint256[] memory withdrawableShares2, ) = delegationManager.getWithdrawableShares(staker2, strats);
            assertLe(withdrawableShares2[0], shares2, "DSF inflated new depositor shares");
            assertApproxEqAbs(
                withdrawableShares2[0],
                shares2,
                (shares2 / 1e17) + 2,
                "New depositor penalized beyond exact WAD truncation bound"
            );
        }

        // Both stakers withdraw and slash is cleared
        IDelegationManagerTypes.Withdrawal memory w1 = _queueWithdrawal(staker1, shares1);
        IDelegationManagerTypes.Withdrawal memory w2 = _queueWithdrawal(staker2, shares2);

        _rollPastWithdrawalAndSlashResolution(0, slashId);

        _completeWithdrawal(staker1, w1);
        _completeWithdrawal(staker2, w2);
        strategyManager.clearBurnOrRedistributableShares(OperatorSet({avs: avs, id: 0}), slashId);

        uint256 totalOut =
            token.balanceOf(staker1) + token.balanceOf(staker2) + token.balanceOf(redistributionRecipient);
        assertLe(token.balanceOf(staker2), amt2, "staker2 extracted profit after post-slash forgiveness");
        assertApproxEqAbs(
            token.balanceOf(staker2),
            amt2,
            (amt2 / 1e17) + 4,
            "staker2 post-slash exit lost funds beyond WAD truncation bound"
        );
        assertLe(totalOut, amt1 + amt2, "Conservation violated across post-slash forgiveness");
    }

    function _addAndAllocateOperatorSet(uint32 opSetId, uint64 mag) internal {
        IStrategy[] memory strats = new IStrategy[](1);
        strats[0] = strategy;

        IAllocationManagerTypes.CreateSetParams[] memory setParams =
            new IAllocationManagerTypes.CreateSetParams[](1);
        setParams[0] = IAllocationManagerTypes.CreateSetParams({operatorSetId: opSetId, strategies: strats});
        vm.prank(avs);
        allocationManager.createOperatorSets(avs, setParams);

        uint32[] memory setIds = new uint32[](1);
        setIds[0] = opSetId;
        vm.prank(operator);
        allocationManager.registerForOperatorSets(
            operator,
            IAllocationManagerTypes.RegisterParams({avs: avs, operatorSetIds: setIds, data: ""})
        );

        uint64[] memory mags = new uint64[](1);
        mags[0] = mag;
        IAllocationManagerTypes.AllocateParams[] memory allocParams =
            new IAllocationManagerTypes.AllocateParams[](1);
        allocParams[0] = IAllocationManagerTypes.AllocateParams({
            operatorSet: OperatorSet({avs: avs, id: opSetId}),
            strategies: strats,
            newMagnitudes: mags
        });
        vm.prank(operator);
        allocationManager.modifyAllocations(operator, allocParams);
        vm.roll(block.number + 2);
    }

    /// @notice Test 4: AllocationManager magnitude conservation and over-allocation / over-slash guards.
    function test_AllocationMagnitudeConservationAndGuards_Fuzz(
        uint64 rawMag1,
        uint64 rawMag2,
        uint64 rawSlash1
    ) public {
        uint64 mag1 = uint64(bound(rawMag1, 1e14, 9e17));
        uint64 mag2 = uint64(bound(rawMag2, 1e14, WAD_64 - mag1));
        uint256 slash1 = bound(rawSlash1, 1e14, WAD_64);

        _setupOperatorAndAVS(0, mag1, false);
        _addAndAllocateOperatorSet(1, mag2);

        // Verify encumberedMagnitude == mag1 + mag2 <= maxMagnitude
        assertEq(allocationManager.getEncumberedMagnitude(operator, strategy), mag1 + mag2, "Encumbered mismatch");
        assertLe(
            allocationManager.getEncumberedMagnitude(operator, strategy),
            allocationManager.getMaxMagnitude(operator, strategy),
            "Encumbered exceeded max magnitude"
        );

        // Slash OperatorSet 0 by slash1
        _slash(0, slash1);

        uint64 encAfter = allocationManager.getEncumberedMagnitude(operator, strategy);
        uint64 maxAfter = allocationManager.getMaxMagnitude(operator, strategy);
        uint64 set0After =
            allocationManager.getAllocation(operator, OperatorSet({avs: avs, id: 0}), strategy).currentMagnitude;
        uint64 set1After =
            allocationManager.getAllocation(operator, OperatorSet({avs: avs, id: 1}), strategy).currentMagnitude;

        // Invariant: OperatorSet 1 magnitude is unaffected by OperatorSet 0 slashing
        assertEq(set1After, mag2, "Unrelated operator set magnitude altered");
        // Invariant: encumberedMagnitude == set0After + set1After <= maxAfter
        assertEq(encAfter, set0After + set1After, "Encumbered != sum of operator set magnitudes");
        assertLe(encAfter, maxAfter, "Encumbered exceeded maxMagnitude after slash");

        // Guard: Over-slashing (> WAD) must revert
        IStrategy[] memory strats = new IStrategy[](1);
        strats[0] = strategy;
        uint256[] memory wads = new uint256[](1);
        wads[0] = uint256(WAD_64) + 1;
        vm.prank(avs);
        vm.expectRevert();
        allocationManager.slashOperator(
            avs,
            IAllocationManagerTypes.SlashingParams({
                operator: operator,
                operatorSetId: 0,
                strategies: strats,
                wadsToSlash: wads,
                description: "Over-slash guard"
            })
        );
    }
}
