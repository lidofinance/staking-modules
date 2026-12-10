// SPDX-FileCopyrightText: 2026 Lido <info@lido.fi>
// SPDX-License-Identifier: GPL-3.0

pragma solidity 0.8.33;

import { Math } from "@openzeppelin/contracts/utils/math/Math.sol";

import { IBaseModule, NodeOperator } from "../interfaces/IBaseModule.sol";
import { ModuleLinearStorage } from "../abstract/ModuleLinearStorage.sol";
import { ValidatorBalanceLimits } from "./ValidatorBalanceLimits.sol";
import { KeyPointerLib } from "./KeyPointerLib.sol";

/// @dev Internal primitives for key balances, operator extra balances, and total module stake accounting.
library StakeTracker {
    /// @dev Increases tracked operator extra balance and total extra stake by the given delta.
    function increaseOperatorBalance(
        ModuleLinearStorage.BaseModuleStorage storage $,
        uint256 operatorId,
        uint256 incrementWei
    ) internal {
        if (incrementWei == 0) return;

        _setOperatorBalance($, operatorId, $.operatorBalances[operatorId] + incrementWei);
        $.totalExtraStake += incrementWei;
    }

    /// @dev Decreases tracked operator extra balance and total extra stake by the given delta.
    function decreaseOperatorBalance(
        ModuleLinearStorage.BaseModuleStorage storage $,
        uint256 operatorId,
        uint256 decrementWei
    ) internal {
        if (decrementWei == 0) return;

        _setOperatorBalance($, operatorId, $.operatorBalances[operatorId] - decrementWei);
        $.totalExtraStake -= decrementWei;
    }

    /// @dev Removes stake once, when a key first enters EXITED or WITHDRAWN.
    function recordValidatorExit(
        ModuleLinearStorage.BaseModuleStorage storage $,
        uint256 nodeOperatorId,
        uint256 pointer
    ) internal {
        NodeOperator storage no = $.nodeOperators[nodeOperatorId];
        uint32 exitedCount = no.totalExitedKeys + 1;
        no.totalExitedKeys = exitedCount;
        $.totalExitedValidators += 1;
        emit IBaseModule.ExitedSigningKeysCountChanged(nodeOperatorId, exitedCount);

        // Retain the per-key balance for withdrawal and slashing penalty calculation.
        decreaseOperatorBalance($, nodeOperatorId, $.keyAllocatedBalance[pointer]);
    }

    /// @dev Replaces a key's allocated balance and applies the same delta to operator and module aggregates.
    function setKeyAllocatedBalance(
        ModuleLinearStorage.BaseModuleStorage storage $,
        uint256 operatorId,
        uint256 keyIndex,
        uint256 balanceWei
    ) internal {
        if (balanceWei > ValidatorBalanceLimits.MAX_EXTRA_BALANCE) revert IBaseModule.InvalidInput();

        uint256 pointer = KeyPointerLib.keyPointer(operatorId, keyIndex);
        uint256 oldBalance = $.keyAllocatedBalance[pointer];
        if (oldBalance == balanceWei) return;

        $.keyAllocatedBalance[pointer] = balanceWei;
        emit IBaseModule.KeyAllocatedBalanceChanged(operatorId, keyIndex, balanceWei);

        if (oldBalance < balanceWei) {
            increaseOperatorBalance($, operatorId, balanceWei - oldBalance);
        } else {
            decreaseOperatorBalance($, operatorId, oldBalance - balanceWei);
        }
    }

    /// @dev Applies a top-up to per-key allocated balance and returns the increment that fits under the key cap.
    ///      Does not update operator or module aggregates; the caller must apply the returned increment separately.
    function applyKeyTopUp(
        mapping(uint256 => uint256) storage keyAllocatedBalance,
        uint256 nodeOperatorId,
        uint256 keyIndex,
        uint256 incrementWei
    ) internal returns (uint256 appliedIncrementWei) {
        uint256 pointer = KeyPointerLib.keyPointer(nodeOperatorId, keyIndex);
        uint256 oldAllocated = keyAllocatedBalance[pointer];
        uint256 updated = Math.min(ValidatorBalanceLimits.MAX_EXTRA_BALANCE, oldAllocated + incrementWei);
        unchecked {
            appliedIncrementWei = updated - oldAllocated;
        }
        if (appliedIncrementWei > 0) {
            keyAllocatedBalance[pointer] = updated;
            emit IBaseModule.KeyAllocatedBalanceChanged(nodeOperatorId, keyIndex, updated);
        }
    }

    /// @dev Returns the operator's tracked stake: base 32 ETH per deposited key without a recorded exit plus stored extra.
    function getOperatorBalance(
        ModuleLinearStorage.BaseModuleStorage storage $,
        uint256 operatorId
    ) internal view returns (uint256) {
        return
            getOperatorNonExitedKeysCount($.nodeOperators[operatorId]) *
            ValidatorBalanceLimits.MIN_ACTIVATION_BALANCE +
            $.operatorBalances[operatorId];
    }

    function getTotalModuleStake(ModuleLinearStorage.BaseModuleStorage storage $) internal view returns (uint256) {
        unchecked {
            return getModuleNonExitedKeysCount($) * ValidatorBalanceLimits.MIN_ACTIVATION_BALANCE + $.totalExtraStake;
        }
    }

    function getOperatorNonExitedKeysCount(NodeOperator storage no) internal view returns (uint256) {
        unchecked {
            return no.totalDepositedKeys - no.totalExitedKeys;
        }
    }

    function getModuleNonExitedKeysCount(
        ModuleLinearStorage.BaseModuleStorage storage $
    ) internal view returns (uint256) {
        unchecked {
            return uint256($.totalDepositedValidators) - $.totalExitedValidators;
        }
    }

    function _setOperatorBalance(
        ModuleLinearStorage.BaseModuleStorage storage $,
        uint256 operatorId,
        uint256 balanceWei
    ) private {
        if ($.operatorBalances[operatorId] == balanceWei) return;
        $.operatorBalances[operatorId] = balanceWei;
        emit IBaseModule.NodeOperatorBalanceUpdated(operatorId, getOperatorBalance($, operatorId));
    }
}
