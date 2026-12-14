// SPDX-FileCopyrightText: 2026 Lido <info@lido.fi>
// SPDX-License-Identifier: GPL-3.0

pragma solidity 0.8.33;

import { AccessControlEnumerable } from "@openzeppelin/contracts/access/extensions/AccessControlEnumerable.sol";

import { BeaconBlockHeader, Slot, Validator, timeToWithdrawable, FAR_FUTURE_EPOCH } from "../lib/Types.sol";
import { PausableWithRoles } from "./PausableWithRoles.sol";
import { GIndex, staticListNodeGIndex, vectorNodeGIndex, progressiveListNodeGIndex } from "../lib/GIndex.sol";
import { GIndices } from "../lib/GIndices.sol";
import { SSZ } from "../lib/SSZ.sol";

import { IBaseVerifier } from "../interfaces/IBaseVerifier.sol";
import { IBaseModule } from "../interfaces/IBaseModule.sol";

/// @notice Beacon state proofs shared by the module verifiers.
abstract contract BaseVerifier is IBaseVerifier, AccessControlEnumerable, PausableWithRoles {
    using SSZ for BeaconBlockHeader;
    using SSZ for Validator;

    // See `BEACON_ROOTS_ADDRESS` constant in the EIP-4788.
    address public constant BEACON_ROOTS = 0x000F3df6D732807Ef1319fB7B8bB8522d0Beac02;

    uint64 public immutable SLOTS_PER_EPOCH;

    uint64 public immutable SECONDS_PER_SLOT;

    /// @dev Count of historical roots per accumulator.
    /// @dev See https://github.com/ethereum/consensus-specs/blob/dev/specs/phase0/beacon-chain.md#time-parameters
    uint64 public constant SLOTS_PER_HISTORICAL_ROOT = 8192;

    /// @dev `BeaconState.payload_expected_withdrawals`, the withdrawals list itself.
    GIndex public constant GI_WITHDRAWALS = GIndices.WITHDRAWALS_GLOAS;

    /// @dev `BeaconState.validators`.
    GIndex public constant GI_VALIDATORS = GIndices.VALIDATORS_GLOAS;

    /// @dev `BeaconState.balances`.
    GIndex public constant GI_BALANCES = GIndices.BALANCES_GLOAS;

    /// @dev `BeaconState.block_roots`.
    GIndex public constant GI_BLOCK_ROOTS = GIndices.BLOCK_ROOTS_GLOAS;

    /// @dev `BeaconState.historical_summaries`.
    GIndex public constant GI_HISTORICAL_SUMMARIES = GIndices.HISTORICAL_SUMMARIES_GLOAS;

    /// @dev `HistoricalSummary.block_summary_root`, the root of the block roots vector.
    GIndex public constant GI_BLOCK_ROOT_IN_SUMMARY = GIndices.BLOCK_ROOT_IN_SUMMARY;

    /// @dev The very first slot the verifier is supposed to accept proofs for.
    Slot public immutable FIRST_SUPPORTED_SLOT;

    /// @dev Historical summaries started accumulating from the slot of Capella fork.
    Slot public immutable CAPELLA_SLOT;

    /// @dev An address withdrawals are supposed to happen to (Lido withdrawal credentials).
    address public immutable WITHDRAWAL_ADDRESS;

    /// @dev Staking module contract.
    IBaseModule public immutable MODULE;

    /// @dev The verifier serves the Gloas state layout only, so `firstSupportedSlot` must not precede the Gloas fork.
    constructor(
        address withdrawalAddress,
        address module,
        uint64 slotsPerEpoch,
        uint64 secondsPerSlot,
        Slot firstSupportedSlot,
        Slot capellaSlot,
        address admin
    ) {
        if (withdrawalAddress == address(0)) revert ZeroWithdrawalAddress();
        if (module == address(0)) revert ZeroModuleAddress();
        if (admin == address(0)) revert ZeroAdminAddress();
        if (slotsPerEpoch == 0 || secondsPerSlot == 0) revert InvalidChainConfig();
        if (capellaSlot > firstSupportedSlot) revert InvalidCapellaSlot();
        if (capellaSlot.unwrap() % SLOTS_PER_HISTORICAL_ROOT != 0) revert InvalidCapellaSlot();

        WITHDRAWAL_ADDRESS = withdrawalAddress;
        MODULE = IBaseModule(module);

        SLOTS_PER_EPOCH = slotsPerEpoch;
        SECONDS_PER_SLOT = secondsPerSlot;

        FIRST_SUPPORTED_SLOT = firstSupportedSlot;
        CAPELLA_SLOT = capellaSlot;

        _grantRole(DEFAULT_ADMIN_ROLE, admin);
    }

    /// @inheritdoc IBaseVerifier
    function processSlashedProof(ProcessSlashedInput calldata data) external whenResumed {
        if (data.recentBlock.header.slot < FIRST_SUPPORTED_SLOT) revert UnsupportedSlot(data.recentBlock.header.slot);

        {
            bytes32 trustedHeaderRoot = _getParentBlockRoot(data.recentBlock.rootsTimestamp);
            if (trustedHeaderRoot != data.recentBlock.header.hashTreeRoot()) revert InvalidBlockHeader();
        }

        if (!data.validator.object.slashed) revert ValidatorIsNotSlashed();

        {
            bytes memory pubkey = MODULE.getSigningKeys(data.validator.nodeOperatorId, data.validator.keyIndex, 1);

            if (keccak256(pubkey) != keccak256(data.validator.object.pubkey)) revert InvalidPublicKey();
        }

        SSZ.verifyProof({
            proof: data.validator.proof,
            root: data.recentBlock.header.stateRoot,
            leaf: data.validator.object.hashTreeRoot(),
            gI: _getValidatorGI(data.validator.index)
        });

        MODULE.reportValidatorSlashing(
            data.validator.nodeOperatorId,
            data.validator.keyIndex,
            timeToWithdrawable(
                data.validator.object.withdrawableEpoch,
                data.recentBlock.header.slot,
                SLOTS_PER_EPOCH,
                SECONDS_PER_SLOT
            )
        );
    }

    /// @inheritdoc IBaseVerifier
    function processExitProof(ProcessExitInput calldata data) external whenResumed {
        if (data.recentBlock.header.slot < FIRST_SUPPORTED_SLOT) revert UnsupportedSlot(data.recentBlock.header.slot);

        {
            bytes32 trustedHeaderRoot = _getParentBlockRoot(data.recentBlock.rootsTimestamp);
            if (trustedHeaderRoot != data.recentBlock.header.hashTreeRoot()) revert InvalidBlockHeader();
        }

        if (data.validator.object.exitEpoch == FAR_FUTURE_EPOCH) revert ValidatorIsNotExiting();

        {
            bytes memory pubkey = MODULE.getSigningKeys(data.validator.nodeOperatorId, data.validator.keyIndex, 1);

            if (keccak256(pubkey) != keccak256(data.validator.object.pubkey)) revert InvalidPublicKey();
        }

        SSZ.verifyProof({
            proof: data.validator.proof,
            root: data.recentBlock.header.stateRoot,
            leaf: data.validator.object.hashTreeRoot(),
            gI: _getValidatorGI(data.validator.index)
        });

        MODULE.reportValidatorExited(data.validator.nodeOperatorId, data.validator.keyIndex);
    }

    /// @dev Proves `data.balanceBlock` through the `data.recentBlock` state block roots, then the validator balance in
    ///      the `data.balanceBlock` state.
    /// @return balanceGwei Validator's balance in gwei.
    function _processRecentBalanceProof(
        ProcessBalanceProofInput calldata data
    ) internal view returns (uint64 balanceGwei) {
        if (data.balanceBlock.header.slot < FIRST_SUPPORTED_SLOT) {
            revert UnsupportedSlot(data.balanceBlock.header.slot);
        }

        {
            bytes32 trustedHeaderRoot = _getParentBlockRoot(data.recentBlock.rootsTimestamp);
            if (trustedHeaderRoot != data.recentBlock.header.hashTreeRoot()) revert InvalidBlockHeader();
        }

        SSZ.verifyProof({
            proof: data.balanceBlock.proof,
            root: data.recentBlock.header.stateRoot,
            leaf: data.balanceBlock.header.hashTreeRoot(),
            gI: _getBlockRootsBlockGI(data.recentBlock.header.slot, data.balanceBlock.header.slot)
        });

        balanceGwei = _processBalanceProof(
            data.validator,
            data.balance,
            data.balanceBlock.header.stateRoot,
            data.balanceBlock.header.slot
        );
    }

    function _getParentBlockRoot(uint64 blockTimestamp) internal view returns (bytes32) {
        (bool success, bytes memory data) = BEACON_ROOTS.staticcall(abi.encode(blockTimestamp));

        if (!success || data.length == 0) revert RootNotFound();

        return abi.decode(data, (bytes32));
    }

    function _processBalanceProof(
        ValidatorWitness calldata validator,
        BalanceWitness calldata balance,
        bytes32 stateRoot,
        Slot stateSlot
    ) internal view returns (uint64 balanceGwei) {
        if (_computeEpochAtSlot(stateSlot) >= validator.object.withdrawableEpoch) {
            revert ValidatorIsWithdrawable();
        }

        {
            bytes memory pubkey = MODULE.getSigningKeys(validator.nodeOperatorId, validator.keyIndex, 1);
            if (keccak256(pubkey) != keccak256(validator.object.pubkey)) revert InvalidPublicKey();
        }

        SSZ.verifyProof({
            proof: validator.proof,
            root: stateRoot,
            leaf: validator.object.hashTreeRoot(),
            gI: _getValidatorGI(validator.index)
        });

        balanceGwei = _verifyValidatorBalance({
            validatorIndex: validator.index,
            balanceNode: balance.node,
            stateRoot: stateRoot,
            proof: balance.proof
        });
    }

    /// @return balanceGwei Validator's balance in gwei.
    function _verifyValidatorBalance(
        uint256 validatorIndex,
        bytes32 balanceNode,
        bytes32 stateRoot,
        bytes32[] calldata proof
    ) internal view returns (uint64 balanceGwei) {
        GIndex gI;

        (gI, balanceGwei) = _getValidatorBalanceNodeInfo(balanceNode, validatorIndex);

        SSZ.verifyProof({ proof: proof, root: stateRoot, leaf: balanceNode, gI: gI });
    }

    function _getHistoricalBlockRootGI(Slot recentSlot, Slot targetSlot) internal view returns (GIndex gI) {
        uint64 targetSlotShifted = targetSlot.unwrap() - CAPELLA_SLOT.unwrap();
        uint64 summaryIndex = targetSlotShifted / SLOTS_PER_HISTORICAL_ROOT;
        uint64 rootIndex = targetSlot.unwrap() % SLOTS_PER_HISTORICAL_ROOT;

        Slot summaryCreatedAtSlot = Slot.wrap(targetSlot.unwrap() - rootIndex + SLOTS_PER_HISTORICAL_ROOT);
        if (summaryCreatedAtSlot > recentSlot) revert HistoricalSummaryDoesNotExist();

        gI = GI_HISTORICAL_SUMMARIES.concat(staticListNodeGIndex(summaryIndex, 24)); // log2(HISTORICAL_ROOTS_LIMIT)
        // historical_summaries[summaryIndex].block_summary_root
        gI = gI.concat(GI_BLOCK_ROOT_IN_SUMMARY);
        gI = gI.concat(vectorNodeGIndex(rootIndex, SLOTS_PER_HISTORICAL_ROOT));
    }

    // From HashConsensus contract.
    function _computeEpochAtSlot(Slot slot) internal view returns (uint256) {
        // See: github.com/ethereum/consensus-specs/blob/dev/specs/phase0/beacon-chain.md#compute_epoch_at_slot
        return slot.unwrap() / SLOTS_PER_EPOCH;
    }

    function __checkRole(bytes32 role) internal view override {
        _checkRole(role);
    }

    /// @return gI Generalized index of the node for the `validatorIndex`.
    /// @return balanceGwei Balance in gwei extracted from the `balanceNode`.
    function _getValidatorBalanceNodeInfo(
        bytes32 balanceNode,
        uint256 validatorIndex
    ) internal pure returns (GIndex gI, uint64 balanceGwei) {
        // `BeaconState.balances` is a list of uint64 values. SSZ packs 4 individual values into a single 32-byte node.
        // Hence, balances[0-3] share the same generalized index.
        gI = _getValidatorBalanceGI(validatorIndex / 4);
        balanceGwei = SSZ.uint64At(balanceNode, validatorIndex);
    }

    function _getValidatorGI(uint256 offset) internal pure returns (GIndex gI) {
        gI = GI_VALIDATORS.concat(progressiveListNodeGIndex(offset));
    }

    function _getWithdrawalGI(uint256 offset) internal pure returns (GIndex gI) {
        gI = GI_WITHDRAWALS.concat(progressiveListNodeGIndex(offset));
    }

    function _getValidatorBalanceGI(uint256 offset) internal pure returns (GIndex gI) {
        gI = GI_BALANCES.concat(progressiveListNodeGIndex(offset));
    }

    /// @dev Generalized index of the `targetSlot` block root in the `recentSlot` state `block_roots`.
    function _getBlockRootsBlockGI(Slot recentSlot, Slot targetSlot) internal pure returns (GIndex gI) {
        // `state.block_roots` at the post-state of `recentSlot` carries the previous block root
        // at index `i % 8192` for `i in [recentSlot - SLOTS_PER_HISTORICAL_ROOT, recentSlot - 1]`,
        // so the target slot must be strictly older than the recent slot and within the ring.
        if (targetSlot.unwrap() >= recentSlot.unwrap()) revert BlockRootNotInRange();
        if (recentSlot.unwrap() - targetSlot.unwrap() > SLOTS_PER_HISTORICAL_ROOT) revert BlockRootNotInRange();

        uint64 rootIndex = targetSlot.unwrap() % SLOTS_PER_HISTORICAL_ROOT;

        gI = GI_BLOCK_ROOTS.concat(vectorNodeGIndex(rootIndex, SLOTS_PER_HISTORICAL_ROOT));
    }
}
