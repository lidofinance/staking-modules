// SPDX-FileCopyrightText: 2026 Lido <info@lido.fi>
// SPDX-License-Identifier: GPL-3.0

pragma solidity 0.8.33;

import { Math } from "@openzeppelin/contracts/utils/math/Math.sol";

import { ICuratedModule } from "./interfaces/ICuratedModule.sol";
import { IMetaRegistry } from "./interfaces/IMetaRegistry.sol";
import { IStakingModule, IStakingModuleV2 } from "./interfaces/IStakingModule.sol";
import { NodeOperator, WithdrawnValidatorInfo } from "./interfaces/IBaseModule.sol";

import { BaseModule } from "./abstract/BaseModule.sol";

import { SigningKeys } from "./lib/SigningKeys.sol";
import { CheckpointBalanceTracker } from "./lib/CheckpointBalanceTracker.sol";
import { StakeTracker } from "./lib/StakeTracker.sol";
import { CuratedDepositAllocator } from "./lib/allocator/CuratedDepositAllocator.sol";
import { NodeOperatorOps } from "./lib/NodeOperatorOps.sol";
import { WithdrawnValidatorLib } from "./lib/WithdrawnValidatorLib.sol";
import { KeyPointerLib } from "./lib/KeyPointerLib.sol";
import { ValidatorBalanceLimits } from "./lib/ValidatorBalanceLimits.sol";
import { TopUpAllocationLib } from "./lib/TopUpAllocationLib.sol";
import { ExcludedTopUpCapacity } from "./lib/ExcludedTopUpCapacity.sol";

contract CuratedModule is ICuratedModule, BaseModule {
    /// @custom:storage-location erc7201:CuratedModule
    struct CuratedModuleStorage {
        mapping(uint256 noKeyIndexPacked => BalanceCheckpoint) lastBalanceCheckpoint;
    }

    /// @inheritdoc ICuratedModule
    bytes32 public constant ENABLE_TOP_UP_ALLOCATION_ROLE = keccak256("ENABLE_TOP_UP_ALLOCATION_ROLE");

    uint64 internal constant INITIALIZED_VERSION = 3;

    IMetaRegistry public immutable META_REGISTRY;

    // keccak256(abi.encode(uint256(keccak256("CuratedModule")) - 1)) & ~bytes32(uint256(0xff))
    bytes32 private constant CURATEDMODULE_STORAGE_LOCATION =
        0x748416948424a2a643c796b7b8213bcf41155fd3a072f0851ad0a3d6ca632500;

    constructor(
        bytes32 moduleType,
        address lidoLocator,
        address parametersRegistry,
        address accounting,
        address exitPenalties,
        address metaRegistry
    ) BaseModule(moduleType, lidoLocator, parametersRegistry, accounting, exitPenalties) {
        if (metaRegistry == address(0)) revert ZeroMetaRegistryAddress();

        META_REGISTRY = IMetaRegistry(metaRegistry);
    }

    /// @dev Initialize contract from scratch. In case of a method call frontrun, the contract instance should be discarded.
    ///      It is recommended to call this method in the same transaction as the deployment transaction
    ///      and perform extensive deployment verification before using the contract instance.
    function initialize(address admin) external override reinitializer(INITIALIZED_VERSION) {
        __BaseModule_init(admin);
    }

    /// @inheritdoc ICuratedModule
    function finalizeUpgradeV3() external reinitializer(INITIALIZED_VERSION) {
        NodeOperatorOps.migrateExitedValidatorsCount(_baseStorage());
        uint256 operatorsCount = _baseStorage().nodeOperatorsCount;
        for (uint256 i; i < operatorsCount; ++i) {
            _syncTopUpCapacity(i);
        }
        _incrementModuleNonce();
    }

    /// @inheritdoc ICuratedModule
    function enableTopUpAllocation(uint256 nodeOperatorId) external {
        _checkRole(ENABLE_TOP_UP_ALLOCATION_ROLE);
        _onlyExistingNodeOperator(nodeOperatorId);
        TopUpAllocationLib.setState(nodeOperatorId, true);
        _syncTopUpCapacity(nodeOperatorId);
        emit TopUpAllocationEnabled(nodeOperatorId);
    }

    /// @inheritdoc ICuratedModule
    function disableTopUpAllocation(uint256 nodeOperatorId) external {
        NodeOperator storage no = _baseStorage().nodeOperators[nodeOperatorId];
        if (no.managerAddress == address(0)) revert NodeOperatorDoesNotExist();
        if ((no.extendedManagerPermissions ? no.managerAddress : no.rewardAddress) != msg.sender) {
            revert SenderIsNotEligible();
        }
        TopUpAllocationLib.setState(nodeOperatorId, false);
        _syncTopUpCapacity(nodeOperatorId);
        emit TopUpAllocationDisabled(nodeOperatorId);
    }

    /// @inheritdoc IStakingModule
    function obtainDepositData(
        uint256 depositsCount,
        bytes calldata depositCalldata // solhint-disable-line no-unused-vars
    ) external returns (bytes memory publicKeys, bytes memory signatures) {
        _checkStakingRouterRole();
        _requireDepositInfoUpToDate();

        BaseModuleStorage storage $ = _baseStorage();
        (uint256 allocated, uint256[] memory operatorIds, uint256[] memory allocations) = CuratedDepositAllocator
            .allocateInitialDeposits($.nodeOperators, $.nodeOperatorsCount, depositsCount);
        if (allocated == 0) return (publicKeys, signatures);
        (publicKeys, signatures) = SigningKeys.initKeysSigsBuf(allocated);

        uint256 loadedKeysCount;
        for (uint256 i; i < allocations.length; ++i) {
            uint256 allocation = allocations[i];
            uint256 operatorId = operatorIds[i];
            NodeOperator storage no = $.nodeOperators[operatorId];

            SigningKeys.loadKeysSigs({
                nodeOperatorId: operatorId,
                startIndex: no.totalDepositedKeys,
                keysCount: allocation,
                pubkeys: publicKeys,
                signatures: signatures,
                bufOffset: loadedKeysCount
            });

            loadedKeysCount += allocation;

            if (no.totalDepositedKeys == 0) $.nodeOperatorFirstDepositAt[operatorId] = block.timestamp;

            // `allocation` is capped by depositableValidatorsCount which is uint32.
            // forge-lint: disable-next-line(unsafe-typecast)
            uint32 totalDepositedKeys = no.totalDepositedKeys + uint32(allocation);
            no.totalDepositedKeys = totalDepositedKeys;
            emit DepositedSigningKeysCountChanged(operatorId, totalDepositedKeys);

            // `allocation` is capped by depositableValidatorsCount which is uint32.
            // forge-lint: disable-next-line(unsafe-typecast)
            uint32 depositableValidatorsCount = no.depositableValidatorsCount - uint32(allocation);
            no.depositableValidatorsCount = depositableValidatorsCount;
            emit DepositableSigningKeysCountChanged(operatorId, depositableValidatorsCount);

            _syncTopUpCapacity(operatorId);
        }
        unchecked {
            // `allocated` is capped by _depositableValidatorsCount which is uint64.
            // forge-lint: disable-next-line(unsafe-typecast)
            $.depositableValidatorsCount -= uint64(allocated);
            // `allocated` is capped by _depositableValidatorsCount which is uint64.
            // forge-lint: disable-next-line(unsafe-typecast)
            $.totalDepositedValidators += uint64(allocated);
        }

        _incrementModuleNonce();
    }

    /// @inheritdoc IStakingModuleV2
    function allocateDeposits(
        uint256 maxDepositAmount,
        uint256[] calldata keyIndices,
        uint256[] calldata operatorIds,
        uint256[] calldata topUpLimits
    ) external returns (bytes[] memory pubkeys, uint256[] memory allocations) {
        _checkStakingRouterRole();
        _requireDepositInfoUpToDate();

        if (keyIndices.length != operatorIds.length || keyIndices.length != topUpLimits.length) revert InvalidInput();

        pubkeys = _loadTopUpPublicKeys(keyIndices, operatorIds);
        if (maxDepositAmount == 0) return (pubkeys, new uint256[](keyIndices.length));

        // Cap top-ups so we don't over-allocate to keys that lost balance due to CL penalties.
        // Repeated (operatorId, keyIndex) pairs share the key's remaining headroom and the operator's allocation.
        // The depositor can request the same total for the key in a single entry.
        uint256[] memory cappedTopUpLimits = NodeOperatorOps.capTopUpLimitsByKeyBalance(
            _baseStorage(),
            operatorIds,
            keyIndices,
            topUpLimits
        );

        bool changed;
        (allocations, changed) = CuratedDepositAllocator.allocateAndDistributeTopUps({
            $: _baseStorage(),
            allocationAmount: maxDepositAmount,
            operatorIds: operatorIds,
            keyIndices: keyIndices,
            topUpLimits: cappedTopUpLimits
        });

        if (changed) _incrementModuleNonce();
    }

    /// @inheritdoc ICuratedModule
    function syncValidatorBalance(
        uint256 nodeOperatorId,
        uint256 keyIndex,
        uint256 currentBalanceWei,
        uint64 balanceSlot
    ) external {
        _checkVerifierRole();
        CheckpointBalanceTracker.syncValidatorBalance({
            $: _baseStorage(),
            lastBalanceCheckpoint: _curatedStorage().lastBalanceCheckpoint,
            nodeOperatorId: nodeOperatorId,
            keyIndex: keyIndex,
            currentBalanceWei: currentBalanceWei,
            balanceSlot: balanceSlot
        });
        _syncTopUpCapacity(nodeOperatorId);
    }

    /// @inheritdoc ICuratedModule
    function reportPartialWithdrawal(
        uint256 nodeOperatorId,
        uint256 keyIndex,
        uint64 withdrawalIndex,
        uint64 withdrawalSlot,
        uint256 currentBalanceWei,
        uint64 balanceSlot
    ) external {
        _checkVerifierRole();
        CheckpointBalanceTracker.reportPartialWithdrawal({
            $: _baseStorage(),
            lastBalanceCheckpoint: _curatedStorage().lastBalanceCheckpoint,
            nodeOperatorId: nodeOperatorId,
            keyIndex: keyIndex,
            withdrawalIndex: withdrawalIndex,
            withdrawalSlot: withdrawalSlot,
            currentBalanceWei: currentBalanceWei,
            balanceSlot: balanceSlot
        });
        _syncTopUpCapacity(nodeOperatorId);
    }

    /// @inheritdoc ICuratedModule
    function notifyNodeOperatorWeightChange(uint256 nodeOperatorId, uint256 oldWeight, uint256 newWeight) external {
        if (msg.sender != address(_metaRegistry())) revert SenderIsNotMetaRegistry();
        if (newWeight == 0) {
            _applyDepositableValidatorsCount({
                no: _baseStorage().nodeOperators[nodeOperatorId],
                nodeOperatorId: nodeOperatorId,
                newCount: 0,
                incrementNonceIfUpdated: false
            });
        } else if (oldWeight == 0) {
            _updateDepositableValidatorsCount({ nodeOperatorId: nodeOperatorId, incrementNonceIfUpdated: false });
        }

        // NOTE: We always increment the nonce since weight change might affect the expected deposit allocation.
        _incrementModuleNonce();
    }

    /// @inheritdoc ICuratedModule
    function isTopUpAllocationEnabled(uint256 nodeOperatorId) external view returns (bool enabled) {
        return TopUpAllocationLib.isEnabled(nodeOperatorId);
    }

    /// @inheritdoc ICuratedModule
    function getLastBalanceCheckpoint(
        uint256 nodeOperatorId,
        uint256 keyIndex
    ) external view returns (uint64 slot, uint64 withdrawalIndex) {
        _onlyValidKeyIndex(nodeOperatorId, keyIndex);
        BalanceCheckpoint storage checkpoint = _curatedStorage().lastBalanceCheckpoint[
            KeyPointerLib.keyPointer(nodeOperatorId, keyIndex)
        ];
        return (checkpoint.slot, checkpoint.withdrawalIndex);
    }

    /// @inheritdoc ICuratedModule
    function getOperatorWeights(
        uint256[] calldata operatorIds
    ) external view returns (uint256[] memory operatorWeights) {
        _requireDepositInfoUpToDate();
        return _metaRegistry().getOperatorWeights(operatorIds);
    }

    /// @inheritdoc ICuratedModule
    function getNodeOperatorWeightAndExternalStake(
        uint256 nodeOperatorId
    ) external view returns (uint256 weight, uint256 externalStake) {
        _requireDepositInfoUpToDate();
        return _metaRegistry().getNodeOperatorWeightAndExternalStake(nodeOperatorId);
    }

    /// @inheritdoc ICuratedModule
    function getNodeOperatorTopUpCapacity(uint256 nodeOperatorId) external view returns (uint256) {
        _requireDepositInfoUpToDate();
        return CuratedDepositAllocator.getOperatorTopUpCapacity(_baseStorage(), nodeOperatorId);
    }

    /// @inheritdoc IStakingModuleV2
    /// @dev A key takes top-ups in whole steps, so its capacity below one top-up step is counted here but never
    ///      accepted. It is not rounded off: that needs rounded key balances, which the stake and the penalties
    ///      are counted from. The remainder is gone once the key is reported at MAX_EFFECTIVE_BALANCE.
    function getTopUpCapacity() external view returns (uint256) {
        BaseModuleStorage storage $ = _baseStorage();
        // Top-ups are not accepted until the deposit info is refreshed. Zero is returned instead of reverting,
        // so the router tops up other modules; a revert would stop the top-ups to all of them.
        if ($.upToDateOperatorDepositInfoCount != $.nodeOperatorsCount) return 0;
        // The excluded capacity never exceeds the capacity of the module: it belongs to the Node Operators the
        // top-up allocation skips, and is updated on every change of them.
        return
            StakeTracker.getModuleNonExitedKeysCount($) *
            ValidatorBalanceLimits.MAX_EXTRA_BALANCE -
            $.totalExtraStake -
            ExcludedTopUpCapacity.total();
    }

    /// @inheritdoc ICuratedModule
    function getDepositAllocationTargets()
        external
        view
        returns (uint256[] memory currentValidators, uint256[] memory targetValidators)
    {
        _requireDepositInfoUpToDate();
        BaseModuleStorage storage $ = _baseStorage();
        return CuratedDepositAllocator.getDepositAllocationTargets($.nodeOperators, $.nodeOperatorsCount);
    }

    /// @inheritdoc ICuratedModule
    function getTopUpAllocationTargets()
        external
        view
        returns (uint256[] memory currentAllocations, uint256[] memory targetAllocations)
    {
        _requireDepositInfoUpToDate();
        return CuratedDepositAllocator.getTopUpAllocationTargets(_baseStorage());
    }

    /// @inheritdoc ICuratedModule
    function getDepositsAllocation(
        uint256 maxDepositAmount
    ) external view returns (uint256 allocated, uint256[] memory operatorIds, uint256[] memory allocations) {
        _requireDepositInfoUpToDate();
        BaseModuleStorage storage $ = _baseStorage();
        uint256 operatorsCount = $.nodeOperatorsCount;
        if (maxDepositAmount == 0 || operatorsCount == 0) return (allocated, operatorIds, allocations);

        uint256[] memory allOperatorIds = new uint256[](operatorsCount);
        for (uint256 i; i < operatorsCount; ++i) {
            allOperatorIds[i] = i;
        }

        (allocated, operatorIds, allocations) = CuratedDepositAllocator.allocateTopUps({
            $: $,
            allocationAmount: maxDepositAmount,
            operatorIds: allOperatorIds
        });
    }

    function _updateDepositInfo(uint256 nodeOperatorId) internal override {
        _metaRegistry().refreshOperatorWeight(nodeOperatorId);
        super._updateDepositInfo(nodeOperatorId);
    }

    function _getWithdrawalPenaltyBasis(
        WithdrawnValidatorInfo memory info
    ) internal view override returns (WithdrawnValidatorLib.PenaltyBasis memory penaltyBasis) {
        uint256 pointer = KeyPointerLib.keyPointer(info.nodeOperatorId, info.keyIndex);
        uint256 balance = ValidatorBalanceLimits.MIN_ACTIVATION_BALANCE + _baseStorage().keyAllocatedBalance[pointer];

        // Use the allocation estimate before finalization, irrespective of the withdrawal amount.
        // Proof ordering can affect this estimate and the final penalty, but scaling is capped at 2048 ETH.
        penaltyBasis.penaltyMultiplier = WithdrawnValidatorLib._getPenaltyMultiplier(
            Math.min(balance, ValidatorBalanceLimits.MAX_EFFECTIVE_BALANCE)
        );
        // Regular withdrawal shortages require manual penalties.
    }

    function _applyDepositableValidatorsCount(
        NodeOperator storage no,
        uint256 nodeOperatorId,
        uint256 newCount,
        bool incrementNonceIfUpdated
    ) internal override returns (bool depositableChanged) {
        if (newCount > 0) {
            uint256 weight = _metaRegistry().getNodeOperatorWeight(nodeOperatorId);
            if (weight == 0) newCount = 0;
        }

        depositableChanged = super._applyDepositableValidatorsCount({
            no: no,
            nodeOperatorId: nodeOperatorId,
            newCount: newCount,
            incrementNonceIfUpdated: incrementNonceIfUpdated
        });

        // Changes of keys, limits and weight of the Node Operator end up here.
        _syncTopUpCapacity(nodeOperatorId);
    }

    /// @dev Updates the excluded top-up capacity of the Node Operator. Has to be called on every change of its
    ///      keys, balance, limits, weight or top-up allocation flag. Two things are picked up only by the next call:
    ///      a capacity below the top-up step left by a top-up, and the end of a slashing settlement period.
    function _syncTopUpCapacity(uint256 nodeOperatorId) internal {
        ExcludedTopUpCapacity.set(
            nodeOperatorId,
            CuratedDepositAllocator.getOperatorExcludedTopUpCapacity(_baseStorage(), nodeOperatorId)
        );
    }

    function _loadTopUpPublicKeys(
        uint256[] calldata keyIndices,
        uint256[] calldata operatorIds
    ) internal view returns (bytes[] memory pubkeys) {
        BaseModuleStorage storage $ = _baseStorage();
        pubkeys = new bytes[](keyIndices.length);
        for (uint256 i; i < keyIndices.length; ++i) {
            uint256 operatorId = operatorIds[i];
            uint256 keyIndex = keyIndices[i];
            if (keyIndex >= $.nodeOperators[operatorId].totalDepositedKeys) revert SigningKeysInvalidOffset();
            pubkeys[i] = SigningKeys.loadKeys(operatorId, keyIndex, 1);
        }
    }

    function _metaRegistry() internal view returns (IMetaRegistry) {
        return META_REGISTRY;
    }

    function _canRequestDepositInfoUpdate() internal view override {
        if (msg.sender != address(_accounting()) && msg.sender != address(_metaRegistry())) {
            revert SenderIsNotEligible();
        }
    }

    function _curatedStorage() internal pure returns (CuratedModuleStorage storage $) {
        assembly ("memory-safe") {
            $.slot := CURATEDMODULE_STORAGE_LOCATION
        }
    }
}
