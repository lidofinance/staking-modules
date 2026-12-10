// SPDX-FileCopyrightText: 2026 Lido <info@lido.fi>
// SPDX-License-Identifier: GPL-3.0

pragma solidity 0.8.33;

import { Verifier } from "src/Verifier.sol";
import { IBaseVerifier } from "src/interfaces/IBaseVerifier.sol";
import { IVerifier } from "src/interfaces/IVerifier.sol";

import { BeaconProofs } from "./BeaconProofs.sol";
import { BaseVerifierProofs } from "./BaseVerifierProofs.sol";

/// @notice Withdrawal proof inputs for the `Verifier` deployed on a fork, see `BaseVerifierProofs` for the shared ones.
library VerifierProofs {
    /// @dev Returns a proof of a full withdrawal of `amount` for the key at `keyIndex` of `noId`.
    function withdrawalProof(
        Verifier verifier,
        uint256 noId,
        uint256 keyIndex,
        uint256 amount
    ) internal returns (IVerifier.ProcessWithdrawalInput memory input) {
        BeaconProofs.ValidatorProof memory proof = BaseVerifierProofs.validatorProof({
            verifier: verifier,
            noId: noId,
            keyIndex: keyIndex,
            balance: amount,
            status: BeaconProofs.ValidatorStatus.Withdrawn
        });
        BeaconProofs.mockBeaconRoot(proof.nextBlockRoot);

        input.withdrawal = IBaseVerifier.WithdrawalWitness({
            offset: proof.withdrawalOffset,
            object: proof.withdrawal,
            proof: proof.withdrawalProof
        });
        input.validator = BaseVerifierProofs.validatorWitness(proof, noId, keyIndex);
        input.recentBlock = BaseVerifierProofs.recentBlock(proof.nextHeader);
        input.withdrawalBlock = IBaseVerifier.HistoricalHeaderWitness({
            header: proof.header,
            proof: proof.blockRootProof
        });
    }
}
