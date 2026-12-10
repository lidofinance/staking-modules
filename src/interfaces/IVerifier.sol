// SPDX-FileCopyrightText: 2026 Lido <info@lido.fi>
// SPDX-License-Identifier: GPL-3.0

pragma solidity 0.8.33;

import { IBaseVerifier } from "./IBaseVerifier.sol";

/// @notice Verifier of the modules settling withdrawals by the full withdrawal amount.
interface IVerifier is IBaseVerifier {
    /// @notice Withdrawal proof input shared by the recent and historical withdrawal flows.
    /// @dev `withdrawalBlock.proof` proves the withdrawal block against `recentBlock` state. The recent flow resolves
    /// it through `block_roots`, while the historical flow resolves it through `historical_summaries`.
    struct ProcessWithdrawalInput {
        WithdrawalWitness withdrawal;
        ValidatorWitness validator;
        RecentHeaderWitness recentBlock;
        // The block that actually contained the withdrawal.
        HistoricalHeaderWitness withdrawalBlock;
    }

    struct ProcessHistoricalBalanceProofInput {
        RecentHeaderWitness recentBlock;
        HistoricalHeaderWitness historicalBlock;
        ValidatorWitness validator;
        BalanceWitness balance;
    }

    error PartialWithdrawal();
    error InvalidMinWithdrawalRatio();

    function MIN_WITHDRAWAL_RATIO() external view returns (uint256);

    /// @notice Verify a withdrawal block through recent state `block_roots` and report the withdrawal to the module.
    /// @dev Slashed validators are settled by `processSlashedProof`.
    /// @param data @see ProcessWithdrawalInput
    function processWithdrawalProof(ProcessWithdrawalInput calldata data) external;

    /// @notice Verify a withdrawal block through recent state `historical_summaries` and report the withdrawal to the module.
    /// @dev Slashed validators are settled by `processSlashedProof`.
    /// @param data @see ProcessWithdrawalInput
    function processHistoricalWithdrawalProof(ProcessWithdrawalInput calldata data) external;

    /// @notice Verify a validator's balance proof from a historical beacon block and sync the key added balance.
    ///         A historical proof is needed because the validator's balance may have increased at some point in the past
    ///         and later decreased (e.g. due to inactivity leak or penalties). A recent proof alone would miss that peak,
    ///         so a historical proof allows capturing the highest observed balance.
    /// @param data The balance proof input containing recent + historical block headers, validator witness, and balance witness.
    function processHistoricalBalanceProof(ProcessHistoricalBalanceProofInput calldata data) external;
}
