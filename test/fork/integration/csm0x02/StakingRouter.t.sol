// SPDX-FileCopyrightText: 2026 Lido <info@lido.fi>
// SPDX-License-Identifier: GPL-3.0

pragma solidity 0.8.33;

import { IStakingModuleV2 } from "src/interfaces/IStakingModule.sol";
import { ICSModule } from "src/interfaces/ICSModule.sol";
import { IBaseModule, NodeOperator } from "src/interfaces/IBaseModule.sol";
import { ValidatorBalanceLimits } from "src/lib/ValidatorBalanceLimits.sol";
import { TopUpQueueOps } from "src/lib/TopUpQueueOps.sol";
import { Vm } from "forge-std/Vm.sol";

import { CSM0x02IntegrationBase } from "../common/ModuleTypeBase.sol";
import { StakingRouterIntegrationTestBase } from "../common/StakingRouter.t.sol";

contract StakingRouterIntegrationTestCSM0x02 is StakingRouterIntegrationTestBase, CSM0x02IntegrationBase {
    uint256 internal constant KEY_BALANCE_CAP =
        ValidatorBalanceLimits.MAX_EFFECTIVE_BALANCE - ValidatorBalanceLimits.MIN_ACTIVATION_BALANCE;

    function setUp() public override {
        super.setUp();

        module.grantRole(module.VERIFIER_ROLE(), address(this));
        module.grantRole(module.REWIND_TOP_UP_QUEUE_ROLE(), address(this));

        _maximizeModuleShare(moduleId);
        _disableDepositsForOtherModules(moduleId);
        hugeDeposit();
    }

    function test_routerDeposit_happyPath_callsObtainDepositDataAndUsesReturnedCount() public assertInvariants {
        (uint256 noId, ) = integrationHelpers.getDepositableNodeOperator(nextAddress());
        NodeOperator memory noBefore = module.getNodeOperator(noId);
        assertGt(noBefore.depositableValidatorsCount, 0);

        (, uint256 depositedBefore, ) = module.getStakingModuleSummary();

        uint256 requestedDeposits = _getExpectedRouterDepositRequestCount();
        assertGt(requestedDeposits, 0);
        vm.expectCall(
            address(module),
            abi.encodeWithSelector(module.obtainDepositData.selector, requestedDeposits, "")
        );
        vm.prank(locator.depositSecurityModule());
        stakingRouter.deposit(moduleId, "");

        (, uint256 depositedAfter, ) = module.getStakingModuleSummary();
        uint256 actualDeposits = depositedAfter - depositedBefore;
        assertEq(actualDeposits, requestedDeposits);

        NodeOperator memory noAfter = module.getNodeOperator(noId);
        uint256 depositedDelta = noAfter.totalDepositedKeys - noBefore.totalDepositedKeys;
        uint256 depositableDelta = noBefore.depositableValidatorsCount - noAfter.depositableValidatorsCount;
        assertGt(depositedDelta, 0);
        assertEq(depositedDelta, depositableDelta);
    }

    function test_allocateDeposits_zeroBudgetReturnsQueueHead() public assertInvariants {
        (uint256 noId, uint256 keyIndex, bytes memory pubkey) = integrationHelpers.getDepositableTopUpNodeOperator(
            nextAddress()
        );
        uint256 nonceBefore = module.getNonce();

        vm.prank(address(stakingRouter));
        (bytes[] memory pubkeys, uint256[] memory allocations) = module.allocateDeposits(
            0,
            UintArr(keyIndex),
            UintArr(noId),
            UintArr(0)
        );

        assertEq(pubkeys.length, 1);
        assertEq(pubkeys[0], pubkey);
        assertEq(allocations, UintArr(0));
        assertEq(module.getNonce(), nonceBefore + 1);
    }

    function test_allocateDeposits_updatesKeyAllocatedBalance() public assertInvariants {
        (uint256 noId, uint256 keyIndex, ) = integrationHelpers.getDepositableTopUpNodeOperator(nextAddress());

        uint256 topUpLimit = 2 ether;
        uint256 expectedMaxDepositAmount = _getExpectedRouterTopUpAmount();
        uint256 keyAllocatedBalanceBefore = module.getKeyAllocatedBalances(noId, keyIndex, 1)[0];
        uint256 remainingCapacity = _remainingTopUpCapacity(noId, keyIndex);
        uint256 cappedLimit = topUpLimit < remainingCapacity ? topUpLimit : remainingCapacity;
        uint256 expectedAllocation = expectedMaxDepositAmount < cappedLimit ? expectedMaxDepositAmount : cappedLimit;

        vm.prank(address(stakingRouter));
        module.allocateDeposits(expectedMaxDepositAmount, UintArr(keyIndex), UintArr(noId), UintArr(topUpLimit));

        uint256 keyAllocatedBalanceAfter = module.getKeyAllocatedBalances(noId, keyIndex, 1)[0];
        assertEq(keyAllocatedBalanceAfter - keyAllocatedBalanceBefore, expectedAllocation);
    }

    function test_allocateDeposits_zeroLimitDequeuesOneQueueItem() public assertInvariants {
        (uint256 noId, uint256 keyIndex, ) = integrationHelpers.getDepositableTopUpNodeOperator(nextAddress());

        (, , uint256 queueLengthBefore, ) = module.getTopUpQueue();
        assertGt(queueLengthBefore, 0);

        vm.prank(address(stakingRouter));
        module.allocateDeposits(0, UintArr(keyIndex), UintArr(noId), UintArr(0));

        (, , uint256 queueLengthAfter, ) = module.getTopUpQueue();
        assertEq(queueLengthAfter + 1, queueLengthBefore);
    }

    function test_allocateDeposits_queueLimitUtilization_unblocksSingleDepositSlot() public assertInvariants {
        uint256 appliedLimit = _forceTopUpQueueOneFreeSlot();
        uint256 depositedAfterFirst = _depositOneThroughRouterAndAssertRequestedOne();

        (, , uint256 queueLengthAfterFirst, ) = module.getTopUpQueue();
        assertEq(queueLengthAfterFirst, appliedLimit);

        (uint256 noId, uint256 keyIndex, ) = integrationHelpers.getDepositableTopUpNodeOperator(nextAddress());

        vm.prank(address(stakingRouter));
        module.allocateDeposits(0, UintArr(keyIndex), UintArr(noId), UintArr(0));

        (, , uint256 queueLengthAfterTopUp, ) = module.getTopUpQueue();
        assertEq(queueLengthAfterTopUp + 1, queueLengthAfterFirst);

        uint256 depositedAfterSecond = _depositOneThroughRouterAndAssertRequestedOne();
        assertEq(depositedAfterSecond, depositedAfterFirst + 1);

        (, , uint256 queueLengthAfterSecond, ) = module.getTopUpQueue();
        assertEq(queueLengthAfterSecond, appliedLimit);
    }

    function test_allocateDeposits_revertsOnInvalidTopUpOrder() public {
        (uint256 queueNoId, uint256 keyIndex, ) = integrationHelpers.getDepositableTopUpNodeOperator(nextAddress());

        vm.expectRevert(ICSModule.InvalidTopUpOrder.selector);
        vm.prank(address(stakingRouter));
        module.allocateDeposits(0, UintArr(keyIndex), UintArr(queueNoId + 1), UintArr(0));
    }

    function test_allocateDeposits_revertsOnUnexpectedExtraKey() public {
        (uint256 noId, uint256 keyIndex, ) = integrationHelpers.getDepositableTopUpNodeOperator(nextAddress());
        // Keep the input length within the queue bounds so the call reaches the extra-key validation.
        integrationHelpers.addNodeOperator(nextAddress(), 1);
        vm.prank(address(stakingRouter));
        module.obtainDepositData(1, "");
        (, , uint256 queueLength, ) = module.getTopUpQueue();
        assertGe(queueLength, 2);

        uint256 remainingCapacity = _remainingTopUpCapacity(noId, keyIndex);
        assertGt(remainingCapacity, 0);

        uint256 budget = remainingCapacity > 1 ether ? remainingCapacity - 1 ether : 0;

        vm.expectRevert(ICSModule.UnexpectedExtraKey.selector);
        vm.prank(address(stakingRouter));
        module.allocateDeposits(
            budget,
            UintArr(keyIndex, keyIndex),
            UintArr(noId, noId),
            UintArr(remainingCapacity, remainingCapacity)
        );
    }

    function test_allocateDeposits_deepRewind_noAllocationForFullyToppedKey() public assertInvariants {
        (uint256[] memory noIds, uint256[] memory keyIdxs, uint256 checkedAt) = _topUpAndDeepRewind(type(uint256).max);

        uint256 keyAllocatedBalanceBefore = module.getKeyAllocatedBalances(noIds[checkedAt], keyIdxs[checkedAt], 1)[0];
        assertLt(_remainingTopUpCapacity(noIds[checkedAt], keyIdxs[checkedAt]), TopUpQueueOps.TOP_UP_STEP);

        (, , uint256 queueLengthBefore, ) = module.getTopUpQueue();

        uint256[] memory topUpLimits = new uint256[](noIds.length);
        for (uint256 i; i < noIds.length; i++) {
            topUpLimits[i] = (i == checkedAt) ? TopUpQueueOps.TOP_UP_STEP : 1 ether;
        }

        uint256 budget = _getExpectedRouterTopUpAmount();
        vm.recordLogs();
        vm.prank(address(stakingRouter));
        module.allocateDeposits(budget, keyIdxs, noIds, topUpLimits);

        assertEq(_countKeyAllocatedBalanceChangedEvents(), 0);
        assertEq(module.getKeyAllocatedBalances(noIds[checkedAt], keyIdxs[checkedAt], 1)[0], keyAllocatedBalanceBefore);
        (, , uint256 queueLengthAfter, ) = module.getTopUpQueue();
        assertEq(queueLengthAfter + noIds.length, queueLengthBefore);
    }

    function test_allocateDeposits_deepRewind_continuesToppedUpKeyToFullCap() public assertInvariants {
        (uint256[] memory noIds, uint256[] memory keyIdxs, uint256 checkedAt) = _topUpAndDeepRewind(1 ether);

        uint256 keyAllocatedBalanceBefore = module.getKeyAllocatedBalances(noIds[checkedAt], keyIdxs[checkedAt], 1)[0];
        uint256 remainingCapacity = _remainingTopUpCapacity(noIds[checkedAt], keyIdxs[checkedAt]);
        assertGt(remainingCapacity, 0);

        (, , uint256 queueLengthBefore, ) = module.getTopUpQueue();

        uint256[] memory topUpLimits = new uint256[](noIds.length);
        for (uint256 i; i < noIds.length; i++) {
            topUpLimits[i] = (i == checkedAt) ? remainingCapacity : 1 ether;
        }

        uint256 budget = _getExpectedRouterTopUpAmount();
        vm.recordLogs();
        vm.prank(address(stakingRouter));
        module.allocateDeposits(budget, keyIdxs, noIds, topUpLimits);

        assertEq(_countKeyAllocatedBalanceChangedEvents(), 1);
        assertEq(
            module.getKeyAllocatedBalances(noIds[checkedAt], keyIdxs[checkedAt], 1)[0],
            keyAllocatedBalanceBefore + remainingCapacity - (remainingCapacity % TopUpQueueOps.TOP_UP_STEP)
        );
        (, , uint256 queueLengthAfter, ) = module.getTopUpQueue();
        assertEq(queueLengthAfter + noIds.length, queueLengthBefore);
    }

    uint256 internal constant DEEP_REWIND_CAP = 128;

    /// @dev Tops up one queue item with the given `topUpLimit`, then deep-rewinds up to
    ///      `DEEP_REWIND_CAP` positions back, covering pre-existing topped-up items in the module.
    ///      Returns arrays for all items from the rewind target through the topped-up item,
    ///      and the index of the explicitly topped-up item.
    function _topUpAndDeepRewind(
        uint256 topUpLimit
    ) internal returns (uint256[] memory noIds, uint256[] memory keyIdxs, uint256 checkedAt) {
        (, , , uint256 initialHead) = module.getTopUpQueue();

        _topUpHeadItem(topUpLimit);

        // Deep rewind up to DEEP_REWIND_CAP positions back, capped at position 0
        uint256 rewindTo = initialHead < DEEP_REWIND_CAP ? 0 : initialHead + 1 - DEEP_REWIND_CAP;
        module.rewindTopUpQueue(rewindTo);

        // Read all items from rewindTo through the topped-up item
        uint256 totalCount = initialHead + 1 - rewindTo;
        checkedAt = totalCount - 1;
        noIds = new uint256[](totalCount);
        keyIdxs = new uint256[](totalCount);

        for (uint256 i; i < totalCount; i++) {
            (noIds[i], keyIdxs[i]) = module.getTopUpQueueItem(i);
        }
    }

    /// @dev Tops up the current head item of the top-up queue with the given limit.
    function _topUpHeadItem(uint256 topUpLimit) internal {
        (uint256 noId, uint256 keyIndex, ) = integrationHelpers.getDepositableTopUpNodeOperator(nextAddress());
        uint256 remaining = _remainingTopUpCapacity(noId, keyIndex);
        uint256 limit = topUpLimit < remaining ? topUpLimit : remaining;

        uint256 budget = _getExpectedRouterTopUpAmount();
        vm.prank(address(stakingRouter));
        module.allocateDeposits(budget, UintArr(keyIndex), UintArr(noId), UintArr(limit));
    }

    function _countKeyAllocatedBalanceChangedEvents() internal returns (uint256 count) {
        bytes32 topic = IBaseModule.KeyAllocatedBalanceChanged.selector;
        Vm.Log[] memory logs = vm.getRecordedLogs();
        for (uint256 i; i < logs.length; i++) {
            if (logs[i].topics.length > 0 && logs[i].topics[0] == topic) count++;
        }
    }

    function _remainingTopUpCapacity(uint256 noId, uint256 keyIndex) internal view returns (uint256) {
        uint256 keyAllocatedBalance = module.getKeyAllocatedBalances(noId, keyIndex, 1)[0];
        if (keyAllocatedBalance >= KEY_BALANCE_CAP) return 0;
        return KEY_BALANCE_CAP - keyAllocatedBalance;
    }

    function _forceTopUpQueueOneFreeSlot() internal returns (uint256 appliedLimit) {
        integrationHelpers.getDepositableNodeOperator(nextAddress());

        bool enabled;
        uint256 queueLimit;
        uint256 queueLengthBefore;
        (enabled, queueLimit, queueLengthBefore, ) = module.getTopUpQueue();
        assertTrue(enabled);

        if (queueLengthBefore == type(uint8).max) {
            (uint256 noId, uint256 keyIndex, ) = integrationHelpers.getDepositableTopUpNodeOperator(nextAddress());

            vm.prank(address(stakingRouter));
            module.allocateDeposits(0, UintArr(keyIndex), UintArr(noId), UintArr(0));

            (, queueLimit, queueLengthBefore, ) = module.getTopUpQueue();
        }

        uint256 targetLimit = queueLengthBefore + 1;
        if (queueLimit != targetLimit) {
            if (!module.hasRole(module.MANAGE_TOP_UP_QUEUE_ROLE(), address(this))) {
                module.grantRole(module.MANAGE_TOP_UP_QUEUE_ROLE(), address(this));
            }
            module.setTopUpQueueLimit(targetLimit);
        }

        uint256 queueLengthStart;
        (, appliedLimit, queueLengthStart, ) = module.getTopUpQueue();
        assertEq(appliedLimit, targetLimit);
        assertEq(queueLengthStart + 1, appliedLimit);
    }

    function _depositOneThroughRouterAndAssertRequestedOne() internal returns (uint256 depositedAfter) {
        (, uint256 depositedBefore, ) = module.getStakingModuleSummary();
        uint256 requestedDeposits = _getExpectedRouterDepositRequestCount();
        assertEq(requestedDeposits, 1);
        vm.expectCall(
            address(module),
            abi.encodeWithSelector(module.obtainDepositData.selector, requestedDeposits, "")
        );
        vm.prank(locator.depositSecurityModule());
        stakingRouter.deposit(moduleId, "");
        (, depositedAfter, ) = module.getStakingModuleSummary();
        assertEq(depositedAfter, depositedBefore + 1);
    }
}
