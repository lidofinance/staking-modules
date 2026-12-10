// SPDX-FileCopyrightText: 2026 Lido <info@lido.fi>
// SPDX-License-Identifier: GPL-3.0

pragma solidity 0.8.33;

import { BaseVerifier } from "src/abstract/BaseVerifier.sol";
import { IBaseVerifier } from "src/interfaces/IBaseVerifier.sol";
import { BeaconBlockHeader } from "src/lib/Types.sol";
import { ValidatorBalanceLimits } from "src/lib/ValidatorBalanceLimits.sol";

import { BeaconProofs } from "./BeaconProofs.sol";

/// @notice Proof inputs shared by the verifiers deployed on a fork, see `BeaconProofs`.
///         `VerifierProofs` and `CuratedVerifierProofs` add the withdrawal proofs of each verifier.
library BaseVerifierProofs {
    /// @dev Returns a proof of slashing of the key at `keyIndex` of `noId`.
    function slashedProof(
        BaseVerifier verifier,
        uint256 noId,
        uint256 keyIndex
    ) internal returns (IBaseVerifier.ProcessSlashedInput memory input) {
        BeaconProofs.ValidatorProof memory proof = validatorProof({
            verifier: verifier,
            noId: noId,
            keyIndex: keyIndex,
            balance: ValidatorBalanceLimits.MIN_ACTIVATION_BALANCE,
            status: BeaconProofs.ValidatorStatus.Slashed
        });
        BeaconProofs.mockBeaconRoot(proof.blockRoot);

        input.validator = validatorWitness(proof, noId, keyIndex);
        input.recentBlock = recentBlock(proof.header);
    }

    /// @dev Returns a proof of a scheduled exit of the key at `keyIndex` of `noId`.
    function exitProof(
        BaseVerifier verifier,
        uint256 noId,
        uint256 keyIndex
    ) internal returns (IBaseVerifier.ProcessExitInput memory input) {
        BeaconProofs.ValidatorProof memory proof = validatorProof({
            verifier: verifier,
            noId: noId,
            keyIndex: keyIndex,
            balance: ValidatorBalanceLimits.MIN_ACTIVATION_BALANCE,
            status: BeaconProofs.ValidatorStatus.Exiting
        });
        BeaconProofs.mockBeaconRoot(proof.blockRoot);

        input.validator = validatorWitness(proof, noId, keyIndex);
        input.recentBlock = recentBlock(proof.header);
    }

    /// @dev Returns a proof of `balance` for the key at `keyIndex` of `noId`.
    function balanceProof(
        BaseVerifier verifier,
        uint256 noId,
        uint256 keyIndex,
        uint256 balance
    ) internal returns (IBaseVerifier.ProcessBalanceProofInput memory input) {
        BeaconProofs.ValidatorProof memory proof = validatorProof({
            verifier: verifier,
            noId: noId,
            keyIndex: keyIndex,
            balance: balance,
            status: BeaconProofs.ValidatorStatus.Active
        });
        BeaconProofs.mockBeaconRoot(proof.nextBlockRoot);

        input.recentBlock = recentBlock(proof.nextHeader);
        input.balanceBlock = IBaseVerifier.HistoricalHeaderWitness({
            header: proof.header,
            proof: proof.blockRootProof
        });
        input.validator = validatorWitness(proof, noId, keyIndex);
        input.balance = IBaseVerifier.BalanceWitness({ node: proof.balanceNode, proof: proof.balanceProof });
    }

    /// @dev Returns a beacon state with the key at `keyIndex` of `noId` in `status`, laid out for `verifier`.
    function validatorProof(
        BaseVerifier verifier,
        uint256 noId,
        uint256 keyIndex,
        uint256 balance,
        BeaconProofs.ValidatorStatus status
    ) internal returns (BeaconProofs.ValidatorProof memory) {
        return
            BeaconProofs.getValidatorProof({
                pubkey: verifier.MODULE().getSigningKeys(noId, keyIndex, 1),
                withdrawalCredentials: verifier.WITHDRAWAL_CREDENTIALS(),
                firstSupportedSlot: verifier.FIRST_SUPPORTED_SLOT(),
                gloasSlot: verifier.GLOAS_SLOT(),
                balance: balance,
                status: status
            });
    }

    function validatorWitness(
        BeaconProofs.ValidatorProof memory proof,
        uint256 noId,
        uint256 keyIndex
    ) internal pure returns (IBaseVerifier.ValidatorWitness memory) {
        return
            IBaseVerifier.ValidatorWitness({
                index: proof.validatorIndex,
                nodeOperatorId: uint32(noId),
                keyIndex: uint32(keyIndex),
                object: proof.validator,
                proof: proof.validatorProof
            });
    }

    function recentBlock(
        BeaconBlockHeader memory header
    ) internal view returns (IBaseVerifier.RecentHeaderWitness memory) {
        return IBaseVerifier.RecentHeaderWitness({ header: header, rootsTimestamp: uint64(block.timestamp) });
    }
}
