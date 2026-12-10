// SPDX-FileCopyrightText: 2026 Lido <info@lido.fi>
// SPDX-License-Identifier: GPL-3.0

pragma solidity 0.8.33;

import { BeaconBlockHeader, Slot, Validator, Withdrawal, gweiToWei } from "./lib/Types.sol";
import { BaseVerifier } from "./abstract/BaseVerifier.sol";
import { SSZ } from "./lib/SSZ.sol";

import { ICuratedVerifier } from "./interfaces/ICuratedVerifier.sol";
import { IBaseVerifier } from "./interfaces/IBaseVerifier.sol";
import { WithdrawnValidatorInfo } from "./interfaces/IBaseModule.sol";
import { ICuratedModule } from "./interfaces/ICuratedModule.sol";
import { ValidatorBalanceLimits } from "./lib/ValidatorBalanceLimits.sol";

/// @notice Verifier of the Curated Module. Validators are reported as withdrawn once they reach their
///         withdrawable epoch, which supports both regular exits and outgoing consolidations. Full withdrawal
///         proofs are not used, and the exit balance shortage is left to the committee.
contract CuratedVerifier is ICuratedVerifier, BaseVerifier {
    using SSZ for BeaconBlockHeader;
    using SSZ for Withdrawal;
    using SSZ for Validator;

    /// @dev The verifier serves the pre-Gloas and Gloas state layouts only, @see `GLOAS_SLOT`.
    constructor(
        bytes32 withdrawalCredentials,
        address module,
        uint64 slotsPerEpoch,
        uint64 secondsPerSlot,
        Slot firstSupportedSlot,
        Slot gloasSlot,
        Slot capellaSlot,
        address admin
    )
        BaseVerifier(
            withdrawalCredentials,
            module,
            slotsPerEpoch,
            secondsPerSlot,
            firstSupportedSlot,
            gloasSlot,
            capellaSlot,
            admin
        )
    {}

    /// @inheritdoc ICuratedVerifier
    function processWithdrawnProof(ProcessWithdrawnInput calldata data) external whenResumed {
        if (data.recentBlock.header.slot < FIRST_SUPPORTED_SLOT) revert UnsupportedSlot(data.recentBlock.header.slot);

        {
            bytes32 trustedHeaderRoot = _getParentBlockRoot(data.recentBlock.rootsTimestamp);
            if (trustedHeaderRoot != data.recentBlock.header.hashTreeRoot()) revert InvalidBlockHeader();
        }

        if (data.validator.object.withdrawalCredentials != WITHDRAWAL_CREDENTIALS) {
            revert InvalidWithdrawalCredentials();
        }

        if (data.validator.object.slashed) revert ValidatorIsSlashed();
        if (_computeEpochAtSlot(data.recentBlock.header.slot) < data.validator.object.withdrawableEpoch) {
            revert ValidatorIsNotWithdrawable();
        }

        {
            bytes memory pubkey = MODULE.getSigningKeys(data.validator.nodeOperatorId, data.validator.keyIndex, 1);

            if (keccak256(pubkey) != keccak256(data.validator.object.pubkey)) revert InvalidPublicKey();
        }

        SSZ.verifyProof({
            proof: data.validator.proof,
            root: data.recentBlock.header.stateRoot,
            leaf: data.validator.object.hashTreeRoot(),
            gI: _getValidatorGI(data.validator.index, data.recentBlock.header.slot)
        });

        MODULE.reportRegularWithdrawnValidator(
            WithdrawnValidatorInfo({
                nodeOperatorId: data.validator.nodeOperatorId,
                keyIndex: data.validator.keyIndex,
                // The proof establishes withdrawability, and Curated settles balance shortages separately.
                exitBalance: 0
            })
        );
    }

    /// @inheritdoc IBaseVerifier
    function processBalanceProof(ProcessBalanceProofInput calldata data) external whenResumed {
        uint64 balanceGwei = _processRecentBalanceProof(data);

        ICuratedModule(address(MODULE)).syncValidatorBalance({
            nodeOperatorId: data.validator.nodeOperatorId,
            keyIndex: data.validator.keyIndex,
            currentBalanceWei: gweiToWei(balanceGwei),
            balanceSlot: data.balanceBlock.header.slot.unwrap()
        });
    }

    /// @inheritdoc ICuratedVerifier
    function processPartialWithdrawalProof(ProcessPartialWithdrawalInput calldata data) external whenResumed {
        if (data.withdrawalBlock.header.slot < FIRST_SUPPORTED_SLOT) {
            revert UnsupportedSlot(data.withdrawalBlock.header.slot);
        }

        {
            bytes32 trustedHeaderRoot = _getParentBlockRoot(data.recentBlock.rootsTimestamp);
            if (trustedHeaderRoot != data.recentBlock.header.hashTreeRoot()) revert InvalidBlockHeader();
        }

        SSZ.verifyProof({
            proof: data.withdrawalBlock.proof,
            root: data.recentBlock.header.stateRoot,
            leaf: data.withdrawalBlock.header.hashTreeRoot(),
            gI: _getBlockRootsBlockGI(data.recentBlock.header.slot, data.withdrawalBlock.header.slot)
        });

        uint256 balanceWei = _processPartialWithdrawalProof(data);

        ICuratedModule(address(MODULE)).reportPartialWithdrawal({
            nodeOperatorId: data.validator.nodeOperatorId,
            keyIndex: data.validator.keyIndex,
            withdrawalIndex: data.withdrawal.object.index,
            withdrawalSlot: data.withdrawalBlock.header.slot.unwrap(),
            currentBalanceWei: balanceWei,
            balanceSlot: data.recentBlock.header.slot.unwrap()
        });
    }

    /// @inheritdoc ICuratedVerifier
    function processHistoricalPartialWithdrawalProof(ProcessPartialWithdrawalInput calldata data) external whenResumed {
        if (data.recentBlock.header.slot < FIRST_SUPPORTED_SLOT) revert UnsupportedSlot(data.recentBlock.header.slot);
        if (data.withdrawalBlock.header.slot < FIRST_SUPPORTED_SLOT) {
            revert UnsupportedSlot(data.withdrawalBlock.header.slot);
        }

        {
            bytes32 trustedHeaderRoot = _getParentBlockRoot(data.recentBlock.rootsTimestamp);
            if (trustedHeaderRoot != data.recentBlock.header.hashTreeRoot()) revert InvalidBlockHeader();
        }

        SSZ.verifyProof({
            proof: data.withdrawalBlock.proof,
            root: data.recentBlock.header.stateRoot,
            leaf: data.withdrawalBlock.header.hashTreeRoot(),
            gI: _getHistoricalBlockRootGI(data.recentBlock.header.slot, data.withdrawalBlock.header.slot)
        });

        uint256 balanceWei = _processPartialWithdrawalProof(data);

        ICuratedModule(address(MODULE)).reportPartialWithdrawal({
            nodeOperatorId: data.validator.nodeOperatorId,
            keyIndex: data.validator.keyIndex,
            withdrawalIndex: data.withdrawal.object.index,
            withdrawalSlot: data.withdrawalBlock.header.slot.unwrap(),
            currentBalanceWei: balanceWei,
            balanceSlot: data.recentBlock.header.slot.unwrap()
        });
    }

    /// @dev `data.recentBlock.header` and `data.withdrawalBlock.header` MUST be trusted at this point.
    /// @return balanceWei Validator's balance in the recent block in wei.
    function _processPartialWithdrawalProof(
        ProcessPartialWithdrawalInput calldata data
    ) internal view returns (uint256 balanceWei) {
        if (data.withdrawal.object.withdrawalAddress != WITHDRAWAL_ADDRESS) {
            revert InvalidWithdrawalAddress();
        }

        if (data.validator.object.slashed) revert ValidatorIsSlashed();
        if (data.withdrawal.object.validatorIndex != data.validator.index) revert InvalidValidatorIndex();

        balanceWei = gweiToWei(
            _processBalanceProof(
                data.validator,
                data.balance,
                data.recentBlock.header.stateRoot,
                data.recentBlock.header.slot
            )
        );

        SSZ.verifyProof({
            proof: data.withdrawal.proof,
            root: data.withdrawalBlock.header.stateRoot,
            leaf: data.withdrawal.object.hashTreeRoot(),
            gI: _getWithdrawalGI(data.withdrawal.offset, data.withdrawalBlock.header.slot)
        });

        if (balanceWei >= ValidatorBalanceLimits.MAX_EFFECTIVE_BALANCE) revert NotPartialWithdrawal();
    }
}
