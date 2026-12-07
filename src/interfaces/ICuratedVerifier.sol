// SPDX-FileCopyrightText: 2026 Lido <info@lido.fi>
// SPDX-License-Identifier: GPL-3.0

pragma solidity 0.8.33;

import { BeaconBlockHeader, Slot, Validator, Withdrawal } from "../lib/Types.sol";
import { GIndex } from "../lib/GIndex.sol";

import { IBaseModule } from "./IBaseModule.sol";

interface ICuratedVerifier {
    struct RecentHeaderWitness {
        BeaconBlockHeader header; // Header of a block which root is a root at rootsTimestamp.
        uint64 rootsTimestamp; // To be passed to the EIP-4788 block roots contract.
    }

    // A witness for a block header which root is accessible either via historical_summaries or block_roots.
    struct HistoricalHeaderWitness {
        BeaconBlockHeader header;
        bytes32[] proof;
    }

    struct WithdrawalWitness {
        uint8 offset; // In the withdrawals list.
        Withdrawal object;
        bytes32[] proof;
    }

    struct ValidatorWitness {
        uint64 index; // Index of a validator in a Beacon state.
        uint32 nodeOperatorId;
        uint32 keyIndex; // Index of the key in the Node Operator's keys storage.
        Validator object;
        bytes32[] proof;
    }

    struct BalanceWitness {
        bytes32 node;
        bytes32[] proof;
    }

    struct ProcessSlashedInput {
        ValidatorWitness validator;
        RecentHeaderWitness recentBlock;
    }

    struct ProcessExitInput {
        ValidatorWitness validator;
        RecentHeaderWitness recentBlock;
    }

    struct ProcessWithdrawnInput {
        ValidatorWitness validator;
        RecentHeaderWitness recentBlock;
    }

    struct ProcessBalanceProofInput {
        RecentHeaderWitness recentBlock;
        // The block containing the balance, proven against `recentBlock` state block roots.
        HistoricalHeaderWitness balanceBlock;
        ValidatorWitness validator;
        BalanceWitness balance;
    }

    struct ProcessPartialWithdrawalInput {
        WithdrawalWitness withdrawal;
        ValidatorWitness validator;
        BalanceWitness balance;
        RecentHeaderWitness recentBlock;
        // The block whose state holds the withdrawal.
        HistoricalHeaderWitness withdrawalBlock;
    }

    error RootNotFound();
    error InvalidBlockHeader();
    error InvalidChainConfig();
    error ValidatorIsSlashed();
    error ValidatorIsNotSlashed();
    error ValidatorIsNotExiting();
    error ValidatorIsNotWithdrawable();
    error ValidatorIsWithdrawable();
    error InvalidWithdrawalCredentials();
    error InvalidWithdrawalAddress();
    error InvalidPublicKey();
    error InvalidValidatorIndex();
    error NotPartialWithdrawal();
    error StaleWithdrawal();
    error UnsupportedSlot(Slot slot);
    error ZeroModuleAddress();
    error ZeroWithdrawalCredentials();
    error ZeroAdminAddress();
    error InvalidGloasSlot();
    error InvalidCapellaSlot();
    error HistoricalSummaryDoesNotExist();
    error BlockRootNotInRange();

    function BEACON_ROOTS() external view returns (address);

    function SLOTS_PER_EPOCH() external view returns (uint64);

    function SECONDS_PER_SLOT() external view returns (uint64);

    function SLOTS_PER_HISTORICAL_ROOT() external view returns (uint64);

    function GI_WITHDRAWALS_PRE_GLOAS() external view returns (GIndex);

    function GI_WITHDRAWALS() external view returns (GIndex);

    function GI_VALIDATORS_PRE_GLOAS() external view returns (GIndex);

    function GI_VALIDATORS() external view returns (GIndex);

    function GI_BALANCES_PRE_GLOAS() external view returns (GIndex);

    function GI_BALANCES() external view returns (GIndex);

    function GI_HISTORICAL_SUMMARIES_PRE_GLOAS() external view returns (GIndex);

    function GI_HISTORICAL_SUMMARIES() external view returns (GIndex);

    function GI_BLOCK_ROOT_IN_SUMMARY() external view returns (GIndex);

    function GI_BLOCK_ROOTS_PRE_GLOAS() external view returns (GIndex);

    function GI_BLOCK_ROOTS() external view returns (GIndex);

    function FIRST_SUPPORTED_SLOT() external view returns (Slot);

    function GLOAS_SLOT() external view returns (Slot);

    function CAPELLA_SLOT() external view returns (Slot);

    function WITHDRAWAL_CREDENTIALS() external view returns (bytes32);

    /// @notice Withdrawal address encoded in the configured withdrawal credentials.
    function WITHDRAWAL_ADDRESS() external view returns (address);

    function MODULE() external view returns (IBaseModule);

    /// @notice Verify proof of a slashed validator and report it to the module
    /// @param data @see ProcessSlashedInput
    function processSlashedProof(ProcessSlashedInput calldata data) external;

    /// @notice Verify a validator's scheduled exit and report it to the module.
    /// @dev The proven `exitEpoch` must differ from `FAR_FUTURE_EPOCH` and may still be in the future.
    /// @param data Validator proof and its recent beacon block header.
    function processExitProof(ProcessExitInput calldata data) external;

    /// @notice Verify that a non-slashed validator has reached its withdrawable epoch and report it to the module as
    ///         withdrawn. Covers both regular exits and outgoing consolidations.
    /// @dev The proof carries no withdrawal amount. Any withdrawal shortage is handled separately.
    /// @param data @see ProcessWithdrawnInput
    function processWithdrawnProof(ProcessWithdrawnInput calldata data) external;

    /// @notice Verify a validator's balance proof from a beacon block available through recent state block roots.
    /// @param data The balance proof input containing recent and balance block headers and proof witnesses.
    function processBalanceProof(ProcessBalanceProofInput calldata data) external;

    /// @notice Verify a partial withdrawal in a beacon block available through recent state block roots and sync the
    ///         key's allocated balance to the validator's balance in the recent block, which may decrease it.
    /// @param data @see ProcessPartialWithdrawalInput
    function processPartialWithdrawalProof(ProcessPartialWithdrawalInput calldata data) external;

    /// @notice Verify a partial withdrawal in a beacon block available through historical summaries and sync the
    ///         key's allocated balance to the validator's balance in the recent block, which may decrease it.
    /// @param data @see ProcessPartialWithdrawalInput
    function processHistoricalPartialWithdrawalProof(ProcessPartialWithdrawalInput calldata data) external;
}
