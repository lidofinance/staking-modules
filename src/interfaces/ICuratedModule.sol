// SPDX-FileCopyrightText: 2026 Lido <info@lido.fi>
// SPDX-License-Identifier: GPL-3.0

pragma solidity 0.8.33;

import { IBaseModule } from "./IBaseModule.sol";
import { IStakingModuleV2 } from "./IStakingModule.sol";
import { IMetaRegistry } from "./IMetaRegistry.sol";

interface ICuratedModule is IBaseModule, IStakingModuleV2 {
    event ValidatorBalanceSynced(
        uint256 indexed nodeOperatorId,
        uint256 indexed keyIndex,
        uint64 balanceSlot,
        uint256 normalizedBalance
    );
    event TopUpAllocationEnabled(uint256 indexed nodeOperatorId);
    event TopUpAllocationDisabled(uint256 indexed nodeOperatorId);

    error ZeroMetaRegistryAddress();
    error SenderIsNotMetaRegistry();
    error BalanceDecreaseNotAllowed();
    error StaleBalanceUpdate();

    /// @notice Role allowed to enable top-up allocation for node operators.
    function ENABLE_TOP_UP_ALLOCATION_ROLE() external view returns (bytes32);

    /// @notice Initializes the contract.
    /// @param admin An address to grant the DEFAULT_ADMIN_ROLE to.
    function initialize(address admin) external;

    /// @notice Synchronizes a key's allocated balance to a verified consensus-layer balance.
    /// @dev Requires a newer balance slot and a changed normalized balance.
    /// @param nodeOperatorId ID of the Node Operator.
    /// @param keyIndex Index of the key in the Node Operator's keys storage.
    /// @param currentBalanceWei Verified consensus-layer validator balance in wei.
    /// @param balanceSlot Slot of the beacon state containing the verified balance.
    /// @param allowDecrease Whether the proof permits decreasing the allocated balance.
    function syncValidatorBalance(
        uint256 nodeOperatorId,
        uint256 keyIndex,
        uint256 currentBalanceWei,
        uint64 balanceSlot,
        bool allowDecrease
    ) external;

    /// @notice Finalizes the upgrade from version 1 to version 2.
    /// @dev Must be called atomically with the proxy upgrade. Fresh deployments use initialize instead.
    ///      Enables top-up allocation for existing operators with totalDepositedKeys > totalWithdrawnKeys.
    function finalizeUpgradeV2() external;

    /// @notice Migrates a V2 proxy to proof-based exit accounting.
    /// @dev Must be called atomically with the proxy upgrade. When upgrading from V1, run finalizeUpgradeV2 first
    ///      in the same transaction.
    function finalizeUpgradeV3() external;

    /// @notice Enables top-up allocation for a node operator.
    /// @param nodeOperatorId ID of the node operator.
    function enableTopUpAllocation(uint256 nodeOperatorId) external;

    /// @notice Disables top-up allocation for a node operator. Only callable by its owner.
    /// @dev Excludes the operator's weight and stake from the executable top-up allocation baseline.
    /// @param nodeOperatorId ID of the node operator.
    function disableTopUpAllocation(uint256 nodeOperatorId) external;

    /// @notice Returns whether top-up allocation is enabled for a node operator.
    /// @param nodeOperatorId ID of the node operator.
    /// @return enabled Whether top-up allocation is enabled.
    function isTopUpAllocationEnabled(uint256 nodeOperatorId) external view returns (bool enabled);

    /// @notice Notifies the module about the weight change of a node operator.
    /// @param nodeOperatorId ID of the Node Operator
    /// @param oldWeight The old weight of the node operator.
    /// @param newWeight The new weight of the node operator.
    function notifyNodeOperatorWeightChange(uint256 nodeOperatorId, uint256 oldWeight, uint256 newWeight) external;

    /// @notice Returns operator weights used for operator-level allocations in the module.
    /// @dev Provides weights from the on-chain allocation strategy used by the module.
    /// @param operatorIds Node operator IDs to query.
    /// @return operatorWeights Weights aligned with operatorIds.
    function getOperatorWeights(
        uint256[] calldata operatorIds
    ) external view returns (uint256[] memory operatorWeights);

    /// @notice Returns effective weight and external stake for a node operator.
    /// @dev Reverts until the module deposit info cache is fully refreshed.
    /// @param nodeOperatorId Node operator ID to query.
    /// @return weight Effective allocation weight.
    /// @return externalStake External stake amount in wei.
    function getNodeOperatorWeightAndExternalStake(
        uint256 nodeOperatorId
    ) external view returns (uint256 weight, uint256 externalStake);

    /// @notice Returns the amount of top-ups a node operator has room for at the moment.
    /// @dev The capacity is `(active validators * 2048 ETH) - node operator balance`, rounded down to the top-up step.
    ///      Zero means the top-up allocation skips the node operator: top-up allocation is disabled, the slashing
    ///      settlement period has not passed, the weight is zero, the explicit target limit is reached,
    ///      or the capacity left is below one top-up step.
    ///      A single top-up gives the node operator at most its share of the amount, see `getDepositsAllocation`.
    ///      Reverts until the module deposit info cache is fully refreshed.
    /// @param nodeOperatorId ID of the node operator.
    /// @return capacity Top-up capacity in wei.
    function getNodeOperatorTopUpCapacity(uint256 nodeOperatorId) external view returns (uint256 capacity);

    /// @notice Returns current deposit allocation targets for all operators.
    /// @dev Target = totalCurrent * operatorWeight / totalWeight (in validator count).
    ///      Includes operators regardless of depositable capacity for informational purposes.
    ///      Actual allocation recalculates shares only across operators with usable capacity,
    ///      so real per-operator amounts may differ from the targets shown here.
    ///      Arrays are indexed by operator id; zero-weight operators have zero values.
    /// @return currentValidators Current active validator count per operator.
    /// @return targetValidators Target validator count per operator.
    function getDepositAllocationTargets()
        external
        view
        returns (uint256[] memory currentValidators, uint256[] memory targetValidators);

    /// @notice Returns current top-up allocation targets for all operators.
    /// @dev `target = totalCurrent * operatorWeight / totalWeight` (in wei).
    ///      Includes operators regardless of whether allocation is enabled or they have usable capacity.
    ///      Actual allocation recalculates shares only across enabled operators outside a slashing settlement period
    ///      with usable capacity whose explicit target limit has not been reached,
    ///      so real per-operator amounts may differ from the targets shown here.
    ///      Arrays are indexed by operator id; zero-weight operators have zero values.
    /// @return currentAllocations Current operator stake in wei.
    /// @return targetAllocations Target operator stake in wei.
    function getTopUpAllocationTargets()
        external
        view
        returns (uint256[] memory currentAllocations, uint256[] memory targetAllocations);

    /// @notice  Method to get list of operators and amount of Eth that can be topped up to operator from depositAmount
    /// @param depositAmount Amount of Eth that can be deposited to module
    function getDepositsAllocation(
        uint256 depositAmount
    ) external view returns (uint256 allocated, uint256[] memory operatorIds, uint256[] memory allocations);

    /// @notice Returns current meta registry.
    function META_REGISTRY() external view returns (IMetaRegistry);
}
