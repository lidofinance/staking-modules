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
    function updateValidatorBalance(
        ModuleLinearStorage.BaseModuleStorage storage $,
        mapping(uint256 noKeyIndexPacked => uint64) storage lastBalanceCheckpointSlot,
        uint256 nodeOperatorId,
        uint256 keyIndex,
        uint256 currentBalanceWei,
        uint64 balanceSlot,
        uint64 withdrawalSlot
    ) external {
        if (nodeOperatorId >= $.nodeOperatorsCount) revert IBaseModule.NodeOperatorDoesNotExist();

        NodeOperator storage no = $.nodeOperators[nodeOperatorId];
        if (keyIndex >= no.totalDepositedKeys) revert IBaseModule.SigningKeysInvalidOffset();

        uint256 pointer = KeyPointerLib.keyPointer(nodeOperatorId, keyIndex);
        if ($.keyStatus[pointer] != ExitStatus.NONE || $.isValidatorSlashed[pointer]) {
            revert IBaseModule.UnreportableBalance();
        }
        if (balanceSlot <= lastBalanceCheckpointSlot[pointer]) revert ICuratedModule.StaleBalanceUpdate();

        uint256 normalizedBalance = ValidatorBalanceLimits.normalizeExtraBalance(currentBalanceWei);
        if (
            normalizedBalance < $.keyAllocatedBalance[pointer] && withdrawalSlot <= lastBalanceCheckpointSlot[pointer]
        ) {
            revert ICuratedModule.BalanceDecreaseNotAllowed();
        }

        if (normalizedBalance == $.keyAllocatedBalance[pointer]) revert IBaseModule.UnreportableBalance();

        lastBalanceCheckpointSlot[pointer] = balanceSlot;
        StakeTracker.setKeyAllocatedBalance($, nodeOperatorId, keyIndex, normalizedBalance);

        emit ICuratedModule.ValidatorBalanceSynced(nodeOperatorId, keyIndex, balanceSlot, normalizedBalance);
    }
}
