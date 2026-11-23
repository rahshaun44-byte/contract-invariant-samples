// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {Deployers} from "../utils/Deployers.sol";
import {IHooks} from "../../src/interfaces/IHooks.sol";
import {IPoolManager} from "../../src/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "../../src/interfaces/callback/IUnlockCallback.sol";
import {PoolManager} from "../../src/PoolManager.sol";
import {Hooks} from "../../src/libraries/Hooks.sol";
import {PoolKey} from "../../src/types/PoolKey.sol";
import {Currency, CurrencyLibrary} from "../../src/types/Currency.sol";
import {BalanceDelta, BalanceDeltaLibrary} from "../../src/types/BalanceDelta.sol";
import {BeforeSwapDelta, toBeforeSwapDelta, BeforeSwapDeltaLibrary} from "../../src/types/BeforeSwapDelta.sol";
import {TransientStateLibrary} from "../../src/libraries/TransientStateLibrary.sol";
import {CurrencySettler} from "../utils/CurrencySettler.sol";
import {MockERC20} from "solmate/src/test/utils/mocks/MockERC20.sol";

/// @notice Configurable audit hook for testing delta conservation, reentrant pool actions, and custom curves
contract AuditProbeHook is IHooks {
    using CurrencySettler for Currency;
    using TransientStateLibrary for IPoolManager;

    IPoolManager public immutable manager;

    int128 public beforeSpecifiedDelta;
    int128 public beforeUnspecifiedDelta;
    int128 public afterUnspecifiedDelta;
    bool public reenterModifyLiquidityInBeforeSwap;
    bool public leaveHookUnsettled;

    constructor(IPoolManager _manager) {
        manager = _manager;
    }

    function configureDeltas(int128 _beforeSpec, int128 _beforeUnspec, int128 _afterUnspec) external {
        beforeSpecifiedDelta = _beforeSpec;
        beforeUnspecifiedDelta = _beforeUnspec;
        afterUnspecifiedDelta = _afterUnspec;
    }

    function setReenterModifyLiquidity(bool _enable) external {
        reenterModifyLiquidityInBeforeSwap = _enable;
    }

    function setLeaveHookUnsettled(bool _unsettled) external {
        leaveHookUnsettled = _unsettled;
    }

    function beforeSwap(address, PoolKey calldata key, IPoolManager.SwapParams calldata params, bytes calldata)
        external
        returns (bytes4, BeforeSwapDelta, uint24)
    {
        if (reenterModifyLiquidityInBeforeSwap) {
            // Reenter PoolManager from inside beforeSwap to add JIT liquidity
            (BalanceDelta liqDelta,) = manager.modifyLiquidity(
                key,
                IPoolManager.ModifyLiquidityParams({tickLower: -60, tickUpper: 60, liquidityDelta: 1e16, salt: 0}),
                ""
            );
            // Settle hook's own liquidity deltas immediately
            if (liqDelta.amount0() < 0) {
                key.currency0.settle(manager, address(this), uint256(int256(-liqDelta.amount0())), false);
            }
            if (liqDelta.amount1() < 0) {
                key.currency1.settle(manager, address(this), uint256(int256(-liqDelta.amount1())), false);
            }
        }

        // Settle or take the hook's own beforeSwap deltas so NonzeroDeltaCount can reach 0 unless testing unsettled revert
        if (!leaveHookUnsettled) {
            (Currency spec, Currency unspec) = (params.amountSpecified < 0 == params.zeroForOne)
                ? (key.currency0, key.currency1)
                : (key.currency1, key.currency0);

            _settleOrTake(spec, beforeSpecifiedDelta);
            _settleOrTake(unspec, beforeUnspecifiedDelta);
        }

        return (
            IHooks.beforeSwap.selector,
            toBeforeSwapDelta(beforeSpecifiedDelta, beforeUnspecifiedDelta),
            0
        );
    }

    function afterSwap(address, PoolKey calldata key, IPoolManager.SwapParams calldata params, BalanceDelta, bytes calldata)
        external
        returns (bytes4, int128)
    {
        if (!leaveHookUnsettled) {
            Currency unspec = (params.amountSpecified < 0 == params.zeroForOne) ? key.currency1 : key.currency0;
            _settleOrTake(unspec, afterUnspecifiedDelta);
        }
        return (IHooks.afterSwap.selector, afterUnspecifiedDelta);
    }

    function _settleOrTake(Currency currency, int128 hookDelta) internal {
        // If hookDelta > 0, hook will receive positive credit from PoolManager -> hook takes it
        // If hookDelta < 0, hook will owe PoolManager -> hook settles it
        if (hookDelta > 0) {
            currency.take(manager, address(this), uint256(int256(hookDelta)), false);
        } else if (hookDelta < 0) {
            currency.settle(manager, address(this), uint256(int256(-hookDelta)), false);
        }
    }

    // Unused IHooks stubs
    function beforeInitialize(address, PoolKey calldata, uint160) external pure returns (bytes4) {
        return IHooks.beforeInitialize.selector;
    }
    function afterInitialize(address, PoolKey calldata, uint160, int24) external pure returns (bytes4) {
        return IHooks.afterInitialize.selector;
    }
    function beforeAddLiquidity(address, PoolKey calldata, IPoolManager.ModifyLiquidityParams calldata, bytes calldata)
        external pure returns (bytes4)
    {
        return IHooks.beforeAddLiquidity.selector;
    }
    function afterAddLiquidity(
        address, PoolKey calldata, IPoolManager.ModifyLiquidityParams calldata, BalanceDelta, BalanceDelta, bytes calldata
    ) external pure returns (bytes4, BalanceDelta) {
        return (IHooks.afterAddLiquidity.selector, BalanceDeltaLibrary.ZERO_DELTA);
    }
    function beforeRemoveLiquidity(address, PoolKey calldata, IPoolManager.ModifyLiquidityParams calldata, bytes calldata)
        external pure returns (bytes4)
    {
        return IHooks.beforeRemoveLiquidity.selector;
    }
    function afterRemoveLiquidity(
        address, PoolKey calldata, IPoolManager.ModifyLiquidityParams calldata, BalanceDelta, BalanceDelta, bytes calldata
    ) external pure returns (bytes4, BalanceDelta) {
        return (IHooks.afterRemoveLiquidity.selector, BalanceDeltaLibrary.ZERO_DELTA);
    }
    function beforeDonate(address, PoolKey calldata, uint256, uint256, bytes calldata) external pure returns (bytes4) {
        return IHooks.beforeDonate.selector;
    }
    function afterDonate(address, PoolKey calldata, uint256, uint256, bytes calldata) external pure returns (bytes4) {
        return IHooks.afterDonate.selector;
    }
}

/// @notice Reentrant native ETH receiver to probe native ETH take() -> receive() -> settle()/take() boundaries
contract ReentrantEthReceiver {
    IPoolManager public immutable manager;
    bool public reenterOnReceive;

    constructor(IPoolManager _manager) {
        manager = _manager;
    }

    function setReenter(bool _reenter) external {
        reenterOnReceive = _reenter;
    }

    receive() external payable {
        if (reenterOnReceive && msg.value > 0) {
            reenterOnReceive = false;
            // Reenter PoolManager while still unlocked: settle ETH back, then take it out cleanly
            manager.sync(CurrencyLibrary.ADDRESS_ZERO);
            manager.settle{value: msg.value}();
            manager.take(CurrencyLibrary.ADDRESS_ZERO, address(this), msg.value);
        }
    }
}

/// @notice Integration-level audit harness directly exercising Uniswap V4 PoolManager (v4.0.0)
contract QF005_HookFlashAccountingAudit is Deployers, IUnlockCallback {
    using CurrencySettler for Currency;
    using TransientStateLibrary for IPoolManager;

    AuditProbeHook hook;
    PoolKey hookKey;

    enum ActionType {
        SWAP_WITH_HOOK,
        NATIVE_REENTRANT_TAKE,
        NAIVE_NATIVE_SETTLE_AFTER_DIRTY_SYNC,
        SAFE_NATIVE_SETTLE_AFTER_DIRTY_SYNC,
        CLEAR_NEGATIVE_DELTA,
        ERC6909_DIRTY_ID_MINT_BURN
    }

    struct CallbackData {
        ActionType action;
        int256 amountSpecified;
        bool zeroForOne;
        uint256 ethAmount;
        address receiver;
    }

    function setUp() public {
        deployFreshManagerAndRouters();
        deployMintAndApprove2Currencies();

        // Deploy hook at an address with BEFORE_SWAP, AFTER_SWAP, BEFORE_SWAP_RETURNS_DELTA, AFTER_SWAP_RETURNS_DELTA flags
        uint160 flags = uint160(
            Hooks.BEFORE_SWAP_FLAG | Hooks.AFTER_SWAP_FLAG
                | Hooks.BEFORE_SWAP_RETURNS_DELTA_FLAG | Hooks.AFTER_SWAP_RETURNS_DELTA_FLAG
        );
        address hookAddr = address(flags);
        deployCodeTo("QF005_HookFlashAccountingAudit.t.sol:AuditProbeHook", abi.encode(manager), hookAddr);
        hook = AuditProbeHook(hookAddr);

        // Fund hook with both currencies for settling negative hook deltas / JIT liquidity
        MockERC20(Currency.unwrap(currency0)).mint(address(hook), 100e18);
        MockERC20(Currency.unwrap(currency1)).mint(address(hook), 100e18);
        vm.startPrank(address(hook));
        MockERC20(Currency.unwrap(currency0)).approve(address(manager), type(uint256).max);
        MockERC20(Currency.unwrap(currency1)).approve(address(manager), type(uint256).max);
        vm.stopPrank();

        // Initialize pool with hook and add liquidity
        (hookKey,) = initPoolAndAddLiquidity(currency0, currency1, IHooks(address(hook)), 3000, SQRT_PRICE_1_1);

        // Initialize native ETH pool and add liquidity
        (nativeKey,) = initPoolAndAddLiquidityETH(
            CurrencyLibrary.ADDRESS_ZERO, currency1, IHooks(address(0)), 3000, SQRT_PRICE_1_1, 10 ether
        );
        vm.deal(address(this), 100 ether);
    }

    function unlockCallback(bytes calldata rawData) external override returns (bytes memory) {
        require(msg.sender == address(manager), "Only PoolManager");
        CallbackData memory cb = abi.decode(rawData, (CallbackData));

        if (cb.action == ActionType.SWAP_WITH_HOOK) {
            uint160 priceLimit = cb.zeroForOne ? MIN_PRICE_LIMIT : MAX_PRICE_LIMIT;
            BalanceDelta delta = manager.swap(
                hookKey,
                IPoolManager.SwapParams({
                    zeroForOne: cb.zeroForOne,
                    amountSpecified: cb.amountSpecified,
                    sqrtPriceLimitX96: priceLimit
                }),
                ""
            );

            // Settle caller's deltas
            if (delta.amount0() < 0) {
                hookKey.currency0.settle(manager, address(this), uint256(int256(-delta.amount0())), false);
            } else if (delta.amount0() > 0) {
                hookKey.currency0.take(manager, address(this), uint256(int256(delta.amount0())), false);
            }

            if (delta.amount1() < 0) {
                hookKey.currency1.settle(manager, address(this), uint256(int256(-delta.amount1())), false);
            } else if (delta.amount1() > 0) {
                hookKey.currency1.take(manager, address(this), uint256(int256(delta.amount1())), false);
            }
            return abi.encode(delta);
        } else if (cb.action == ActionType.NATIVE_REENTRANT_TAKE) {
            // Take native ETH into reentrant receiver, then settle back
            manager.take(CurrencyLibrary.ADDRESS_ZERO, cb.receiver, cb.ethAmount);
            manager.sync(CurrencyLibrary.ADDRESS_ZERO);
            manager.settle{value: cb.ethAmount}();
            return "";
        } else if (cb.action == ActionType.NAIVE_NATIVE_SETTLE_AFTER_DIRTY_SYNC) {
            // Take ETH, then attempt native settle WITHOUT calling sync(ADDRESS_ZERO)
            manager.take(CurrencyLibrary.ADDRESS_ZERO, address(this), cb.ethAmount);
            manager.settle{value: cb.ethAmount}();
            return "";
        } else if (cb.action == ActionType.SAFE_NATIVE_SETTLE_AFTER_DIRTY_SYNC) {
            // Take ETH, call sync(ADDRESS_ZERO) to clear dirty transient slot, then settle
            manager.take(CurrencyLibrary.ADDRESS_ZERO, address(this), cb.ethAmount);
            manager.sync(CurrencyLibrary.ADDRESS_ZERO);
            manager.settle{value: cb.ethAmount}();
            return "";
        } else if (cb.action == ActionType.CLEAR_NEGATIVE_DELTA) {
            // Take 1000 wei (creates -1000 negative delta = debt owed to PoolManager)
            manager.take(currency0, address(this), 1000);
            // Attempt to clear 1000 (must revert with MustClearExactPositiveDelta)
            manager.clear(currency0, 1000);
            return "";
        } else if (cb.action == ActionType.ERC6909_DIRTY_ID_MINT_BURN) {
            // Construct an aliased ID with non-zero upper 96 bits
            uint256 canonicalId = currency0.toId();
            uint256 dirtyId = canonicalId | (uint256(0xdeadbeef) << 160);

            // Mint using dirtyId, settle currency0
            manager.mint(address(this), dirtyId, 1000);
            currency0.settle(manager, address(this), 1000, false);

            // Verify balance was credited strictly to canonicalId, NOT dirtyId
            assertEq(manager.balanceOf(address(this), canonicalId), 1000, "Canonical ID must hold balance");
            assertEq(manager.balanceOf(address(this), dirtyId), 0, "Dirty ID must have 0 balance");

            // Burn using dirtyId (canonicalizes to canonicalId) and take currency0 back
            manager.burn(address(this), dirtyId, 1000);
            manager.take(currency0, address(this), 1000);

            assertEq(manager.balanceOf(address(this), canonicalId), 0, "Canonical ID must be 0 after burn");
            return "";
        }
        return "";
    }

    /// @notice Test 1: Fuzzes beforeSwap + afterSwap hook deltas (including NoOp custom curve) and verifies strict solvency
    function test_HookSwapDeltaConservation_Fuzz(
        int64 swapAmtRaw,
        int64 beforeSpecRaw,
        int64 beforeUnspecRaw,
        int64 afterUnspecRaw
    ) public {
        // Bound exact-input swap amount to [-1e15, -1000]
        int256 swapAmount = -int256(bound(int256(swapAmtRaw), 1000, 1e15));
        // Bound beforeSpecDelta so it stays in [0, -swapAmount] (exact-in cannot flip to exact-out)
        int128 beforeSpec = int128(bound(int256(beforeSpecRaw), 0, -swapAmount));
        int128 beforeUnspec = int128(bound(int256(beforeUnspecRaw), -1e15, 1e15));
        int128 afterUnspec = int128(bound(int256(afterUnspecRaw), -1e15, 1e15));

        hook.configureDeltas(beforeSpec, beforeUnspec, afterUnspec);
        hook.setReenterModifyLiquidity(false);
        hook.setLeaveHookUnsettled(false);

        uint256 bal0Before = currency0.balanceOf(address(manager)) + currency0.balanceOf(address(hook)) + currency0.balanceOf(address(this));
        uint256 bal1Before = currency1.balanceOf(address(manager)) + currency1.balanceOf(address(hook)) + currency1.balanceOf(address(this));

        manager.unlock(
            abi.encode(
                CallbackData({
                    action: ActionType.SWAP_WITH_HOOK,
                    amountSpecified: swapAmount,
                    zeroForOne: true,
                    ethAmount: 0,
                    receiver: address(0)
                })
            )
        );

        // Strict system-wide conservation of both tokens (zero leakage / zero creation)
        uint256 bal0After = currency0.balanceOf(address(manager)) + currency0.balanceOf(address(hook)) + currency0.balanceOf(address(this));
        uint256 bal1After = currency1.balanceOf(address(manager)) + currency1.balanceOf(address(hook)) + currency1.balanceOf(address(this));

        assertEq(bal0After, bal0Before, "Token0 total conservation violated");
        assertEq(bal1After, bal1Before, "Token1 total conservation violated");
        assertEq(manager.getNonzeroDeltaCount(), 0, "NonzeroDeltaCount must be 0 post-unlock");
    }

    /// @notice Test 2: Verifies that an unsettled hook delta strictly reverts unlock() with CurrencyNotSettled
    function test_UnsettledHookDeltaRevertsUnlock() public {
        hook.configureDeltas(500, 0, 0);
        hook.setLeaveHookUnsettled(true);

        vm.expectRevert(IPoolManager.CurrencyNotSettled.selector);
        manager.unlock(
            abi.encode(
                CallbackData({
                    action: ActionType.SWAP_WITH_HOOK,
                    amountSpecified: -1000,
                    zeroForOne: true,
                    ethAmount: 0,
                    receiver: address(0)
                })
            )
        );
    }

    /// @notice Test 3: Reentrant modifyLiquidity inside beforeSwap preserves flash accounting & solvency
    function test_ReentrantHookModifyLiquidityDuringSwap() public {
        hook.configureDeltas(200, -100, 50);
        hook.setReenterModifyLiquidity(true);
        hook.setLeaveHookUnsettled(false);

        uint256 bal0Before = currency0.balanceOf(address(manager)) + currency0.balanceOf(address(hook)) + currency0.balanceOf(address(this));
        uint256 bal1Before = currency1.balanceOf(address(manager)) + currency1.balanceOf(address(hook)) + currency1.balanceOf(address(this));

        manager.unlock(
            abi.encode(
                CallbackData({
                    action: ActionType.SWAP_WITH_HOOK,
                    amountSpecified: -10000,
                    zeroForOne: true,
                    ethAmount: 0,
                    receiver: address(0)
                })
            )
        );

        uint256 bal0After = currency0.balanceOf(address(manager)) + currency0.balanceOf(address(hook)) + currency0.balanceOf(address(this));
        uint256 bal1After = currency1.balanceOf(address(manager)) + currency1.balanceOf(address(hook)) + currency1.balanceOf(address(this));

        assertEq(bal0After, bal0Before, "Token0 conservation violated on reentrant JIT");
        assertEq(bal1After, bal1Before, "Token1 conservation violated on reentrant JIT");
        assertEq(manager.getNonzeroDeltaCount(), 0, "NonzeroDeltaCount must be 0");
    }

    /// @notice Test 4: Native ETH take() into a reentrant receiver calling settle() + take() preserves ETH solvency
    function test_NativeEthReentrantTakeAndSettle() public {
        ReentrantEthReceiver receiver = new ReentrantEthReceiver(manager);
        receiver.setReenter(true);

        uint256 managerEthBefore = address(manager).balance;
        assertGe(managerEthBefore, 0.001 ether, "PoolManager must hold ETH reserves");

        manager.unlock(
            abi.encode(
                CallbackData({
                    action: ActionType.NATIVE_REENTRANT_TAKE,
                    amountSpecified: 0,
                    zeroForOne: false,
                    ethAmount: 0.001 ether,
                    receiver: address(receiver)
                })
            )
        );

        assertEq(address(manager).balance, managerEthBefore, "Manager ETH balance must be preserved");
        assertEq(address(receiver).balance, 0.001 ether, "Receiver should hold 0.001 ETH");
        assertEq(manager.getNonzeroDeltaCount(), 0, "NonzeroDeltaCount must be 0");
    }

    /// @notice Test 5: Confirms cross-unlock transient CURRENCY_SLOT persistence (PoolManager.sol:346 caveat)
    function test_TransientSyncDirtySlotCrossUnlockDoS() public noIsolate {
        // External caller (or earlier tx step) calls sync(ERC20) without settling
        manager.sync(currency0);

        // Naive native ETH settle without sync(ADDRESS_ZERO) reverts with NonzeroNativeValue
        vm.expectRevert(IPoolManager.NonzeroNativeValue.selector);
        manager.unlock(
            abi.encode(
                CallbackData({
                    action: ActionType.NAIVE_NATIVE_SETTLE_AFTER_DIRTY_SYNC,
                    amountSpecified: 0,
                    zeroForOne: false,
                    ethAmount: 0.001 ether,
                    receiver: address(this)
                })
            )
        );

        // Calling sync(ADDRESS_ZERO) before settle{value: ...}() cleanly resets transient CURRENCY_SLOT
        manager.sync(currency0);
        manager.unlock(
            abi.encode(
                CallbackData({
                    action: ActionType.SAFE_NATIVE_SETTLE_AFTER_DIRTY_SYNC,
                    amountSpecified: 0,
                    zeroForOne: false,
                    ethAmount: 0.001 ether,
                    receiver: address(this)
                })
            )
        );
    }

    /// @notice Test 6: Verifies clear() cannot forgive a negative debt delta
    function test_ClearCannotForgiveNegativeDelta() public {
        vm.expectRevert(IPoolManager.MustClearExactPositiveDelta.selector);
        manager.unlock(
            abi.encode(
                CallbackData({
                    action: ActionType.CLEAR_NEGATIVE_DELTA,
                    amountSpecified: 0,
                    zeroForOne: false,
                    ethAmount: 0,
                    receiver: address(0)
                })
            )
        );
    }

    /// @notice Test 7: Verifies ERC6909 mint/burn canonicalizes aliased IDs with dirty upper 96 bits
    function test_ERC6909MintBurnIdAliasSafety() public {
        manager.unlock(
            abi.encode(
                CallbackData({
                    action: ActionType.ERC6909_DIRTY_ID_MINT_BURN,
                    amountSpecified: 0,
                    zeroForOne: false,
                    ethAmount: 0,
                    receiver: address(0)
                })
            )
        );
    }
}
