// SPDX-FileCopyrightText: 2026 Lido <info@lido.fi>
// SPDX-License-Identifier: GPL-3.0

pragma solidity 0.8.33;

import { IBaseModule, ExitStatus, NodeOperator } from "../interfaces/IBaseModule.sol";
import { ICuratedModule } from "../interfaces/ICuratedModule.sol";
import { ModuleLinearStorage } from "../abstract/ModuleLinearStorage.sol";

import { KeyPointerLib } from "./KeyPointerLib.sol";
import { StakeTracker } from "./StakeTracker.sol";
import { ValidatorBalanceLimits } from "./ValidatorBalanceLimits.sol";

/// @dev Applies slot-ordered balance checkpoints with an explicit balance-decrease policy.
library CheckpointBalanceTracker {
    function syncValidatorBalance(
        ModuleLinearStorage.BaseModuleStorage storage $,
        mapping(uint256 noKeyIndexPacked => ICuratedModule.BalanceCheckpoint) storage lastBalanceCheckpoint,
        uint256 nodeOperatorId,
        uint256 keyIndex,
        uint256 currentBalanceWei,
        uint64 balanceSlot
    ) external {
        _update({
            $: $,
            lastBalanceCheckpoint: lastBalanceCheckpoint,
            nodeOperatorId: nodeOperatorId,
            keyIndex: keyIndex,
            currentBalanceWei: currentBalanceWei,
            balanceSlot: balanceSlot,
            allowDecrease: false
        });
    }

    function reportPartialWithdrawal(
        ModuleLinearStorage.BaseModuleStorage storage $,
        mapping(uint256 noKeyIndexPacked => ICuratedModule.BalanceCheckpoint) storage lastBalanceCheckpoint,
        uint256 nodeOperatorId,
        uint256 keyIndex,
        uint64 withdrawalIndex,
        uint64 withdrawalSlot,
        uint256 currentBalanceWei,
        uint64 balanceSlot
    ) external {
        ICuratedModule.BalanceCheckpoint storage checkpoint = lastBalanceCheckpoint[
            KeyPointerLib.keyPointer(nodeOperatorId, keyIndex)
        ];
        if (withdrawalSlot <= checkpoint.slot || withdrawalIndex <= checkpoint.withdrawalIndex) {
            revert ICuratedModule.StaleWithdrawal();
        }
        _update({
            $: $,
            lastBalanceCheckpoint: lastBalanceCheckpoint,
            nodeOperatorId: nodeOperatorId,
            keyIndex: keyIndex,
            currentBalanceWei: currentBalanceWei,
            balanceSlot: balanceSlot,
            allowDecrease: true
        });
        checkpoint.withdrawalIndex = withdrawalIndex;

        emit ICuratedModule.PartialWithdrawalReported(nodeOperatorId, keyIndex, withdrawalIndex);
    }

    function _update(
        ModuleLinearStorage.BaseModuleStorage storage $,
        mapping(uint256 noKeyIndexPacked => ICuratedModule.BalanceCheckpoint) storage lastBalanceCheckpoint,
        uint256 nodeOperatorId,
        uint256 keyIndex,
        uint256 currentBalanceWei,
        uint64 balanceSlot,
        bool allowDecrease
    ) private {
        if (nodeOperatorId >= $.nodeOperatorsCount) revert IBaseModule.NodeOperatorDoesNotExist();

        NodeOperator storage no = $.nodeOperators[nodeOperatorId];
        if (keyIndex >= no.totalDepositedKeys) revert IBaseModule.SigningKeysInvalidOffset();

        uint256 pointer = KeyPointerLib.keyPointer(nodeOperatorId, keyIndex);
        if ($.keyStatus[pointer] != ExitStatus.NONE || $.isValidatorSlashed[pointer]) {
            revert IBaseModule.UnreportableBalance();
        }
        if (balanceSlot <= lastBalanceCheckpoint[pointer].slot) revert ICuratedModule.StaleBalanceUpdate();

        uint256 normalizedBalance = ValidatorBalanceLimits.normalizeExtraBalance(currentBalanceWei);
        if (!allowDecrease && normalizedBalance < $.keyAllocatedBalance[pointer]) {
            revert ICuratedModule.BalanceDecreaseNotAllowed();
        }

        if (normalizedBalance == $.keyAllocatedBalance[pointer]) revert IBaseModule.UnreportableBalance();

        lastBalanceCheckpoint[pointer].slot = balanceSlot;
        StakeTracker.setKeyAllocatedBalance($, nodeOperatorId, keyIndex, normalizedBalance);

        emit ICuratedModule.ValidatorBalanceSynced(nodeOperatorId, keyIndex, balanceSlot, normalizedBalance);
    }
}
