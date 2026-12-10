// SPDX-FileCopyrightText: 2026 Lido <info@lido.fi>
// SPDX-License-Identifier: GPL-3.0

pragma solidity 0.8.33;

import { IBaseVerifier } from "./IBaseVerifier.sol";

/// @notice Verifier of the Curated Module, settling withdrawals by the withdrawable epoch and partial withdrawals.
interface ICuratedVerifier is IBaseVerifier {
    struct ProcessWithdrawnInput {
        ValidatorWitness validator;
        RecentHeaderWitness recentBlock;
    }

    struct ProcessPartialWithdrawalInput {
        WithdrawalWitness withdrawal;
        ValidatorWitness validator;
        BalanceWitness balance;
        RecentHeaderWitness recentBlock;
        // The block whose state holds the withdrawal.
        HistoricalHeaderWitness withdrawalBlock;
    }

    error NotPartialWithdrawal();

    /// @notice Verify that a non-slashed validator has reached its withdrawable epoch and report it to the module as
    ///         withdrawn. Covers both regular exits and outgoing consolidations.
    /// @dev The proof carries no withdrawal amount. Any withdrawal shortage is handled separately.
    /// @param data @see ProcessWithdrawnInput
    function processWithdrawnProof(ProcessWithdrawnInput calldata data) external;

    /// @notice Verify a partial withdrawal in a beacon block available through recent state block roots and sync the
    ///         key's allocated balance to the validator's balance in the recent block, which may decrease it.
    /// @param data @see ProcessPartialWithdrawalInput
    function processPartialWithdrawalProof(ProcessPartialWithdrawalInput calldata data) external;

    /// @notice Verify a partial withdrawal in a beacon block available through historical summaries and sync the
    ///         key's allocated balance to the validator's balance in the recent block, which may decrease it.
    /// @param data @see ProcessPartialWithdrawalInput
    function processHistoricalPartialWithdrawalProof(ProcessPartialWithdrawalInput calldata data) external;
}
