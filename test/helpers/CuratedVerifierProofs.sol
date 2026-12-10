// SPDX-FileCopyrightText: 2026 Lido <info@lido.fi>
// SPDX-License-Identifier: GPL-3.0

pragma solidity 0.8.33;

import { CuratedVerifier } from "src/CuratedVerifier.sol";
import { ICuratedVerifier } from "src/interfaces/ICuratedVerifier.sol";
import { ValidatorBalanceLimits } from "src/lib/ValidatorBalanceLimits.sol";

import { BeaconProofs } from "./BeaconProofs.sol";
import { BaseVerifierProofs } from "./BaseVerifierProofs.sol";

/// @notice Withdrawal proof inputs for the `CuratedVerifier` deployed on a fork, see `BaseVerifierProofs` for the
///         shared ones.
library CuratedVerifierProofs {
    /// @dev Returns a proof that the key at `keyIndex` of `noId` has reached the withdrawable epoch.
    function withdrawnProof(
        CuratedVerifier verifier,
        uint256 noId,
        uint256 keyIndex
    ) internal returns (ICuratedVerifier.ProcessWithdrawnInput memory input) {
        BeaconProofs.ValidatorProof memory proof = BaseVerifierProofs.validatorProof({
            verifier: verifier,
            noId: noId,
            keyIndex: keyIndex,
            balance: ValidatorBalanceLimits.MIN_ACTIVATION_BALANCE,
            status: BeaconProofs.ValidatorStatus.Withdrawn
        });
        BeaconProofs.mockBeaconRoot(proof.blockRoot);

        input.validator = BaseVerifierProofs.validatorWitness(proof, noId, keyIndex);
        input.recentBlock = BaseVerifierProofs.recentBlock(proof.header);
    }
}
