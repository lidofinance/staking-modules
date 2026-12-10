// SPDX-FileCopyrightText: 2026 Lido <info@lido.fi>
// SPDX-License-Identifier: GPL-3.0

pragma solidity 0.8.33;

import { BeaconBlockHeader, Slot, Validator, Withdrawal, gweiToWei } from "./lib/Types.sol";
import { BaseVerifier } from "./abstract/BaseVerifier.sol";
import { SSZ } from "./lib/SSZ.sol";

import { IVerifier } from "./interfaces/IVerifier.sol";
import { IBaseVerifier } from "./interfaces/IBaseVerifier.sol";
import { WithdrawnValidatorInfo } from "./interfaces/IBaseModule.sol";
import { ICSModule } from "./interfaces/ICSModule.sol";
import { ValidatorBalanceLimits } from "./lib/ValidatorBalanceLimits.sol";

/// @notice Verifier of the modules settling withdrawals by the full withdrawal amount.
contract Verifier is IVerifier, BaseVerifier {
    using SSZ for BeaconBlockHeader;
    using SSZ for Withdrawal;
    using SSZ for Validator;

    uint256 internal constant MAX_BP = 10_000;

    /// @dev Minimum withdrawal amount as a ratio of the expected validator balance,
    ///      expressed in basis points (10 000 = 100%).
    uint256 public immutable MIN_WITHDRAWAL_RATIO;

    /// @dev The verifier serves the pre-Gloas and Gloas state layouts only, @see `GLOAS_SLOT`.
    constructor(
        bytes32 withdrawalCredentials,
        address module,
        uint64 slotsPerEpoch,
        uint64 secondsPerSlot,
        Slot firstSupportedSlot,
        Slot gloasSlot,
        Slot capellaSlot,
        uint256 minWithdrawalRatio,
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
    {
        if (minWithdrawalRatio == 0 || minWithdrawalRatio > MAX_BP) revert InvalidMinWithdrawalRatio();

        MIN_WITHDRAWAL_RATIO = minWithdrawalRatio;
    }

    /// @inheritdoc IVerifier
    function processWithdrawalProof(ProcessWithdrawalInput calldata data) external whenResumed {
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

        {
            bytes memory pubkey = MODULE.getSigningKeys(data.validator.nodeOperatorId, data.validator.keyIndex, 1);

            if (keccak256(pubkey) != keccak256(data.validator.object.pubkey)) revert InvalidPublicKey();
        }

        uint256 withdrawalAmount = _processWithdrawalProof({
            withdrawal: data.withdrawal,
            validator: data.validator,
            header: data.withdrawalBlock.header,
            nodeOperatorId: data.validator.nodeOperatorId,
            keyIndex: data.validator.keyIndex
        });

        MODULE.reportRegularWithdrawnValidator(
            WithdrawnValidatorInfo({
                nodeOperatorId: data.validator.nodeOperatorId,
                keyIndex: data.validator.keyIndex,
                exitBalance: withdrawalAmount
            })
        );
    }

    /// @inheritdoc IVerifier
    function processHistoricalWithdrawalProof(ProcessWithdrawalInput calldata data) external whenResumed {
        if (data.recentBlock.header.slot < FIRST_SUPPORTED_SLOT) revert UnsupportedSlot(data.recentBlock.header.slot);
        if (data.withdrawalBlock.header.slot < FIRST_SUPPORTED_SLOT) {
            revert UnsupportedSlot(data.withdrawalBlock.header.slot);
        }

        {
            bytes32 trustedHeaderRoot = _getParentBlockRoot(data.recentBlock.rootsTimestamp);
            bytes32 headerRoot = data.recentBlock.header.hashTreeRoot();
            if (trustedHeaderRoot != headerRoot) revert InvalidBlockHeader();
        }

        {
            bytes memory pubkey = MODULE.getSigningKeys(data.validator.nodeOperatorId, data.validator.keyIndex, 1);

            if (keccak256(pubkey) != keccak256(data.validator.object.pubkey)) revert InvalidPublicKey();
        }

        SSZ.verifyProof({
            proof: data.withdrawalBlock.proof,
            root: data.recentBlock.header.stateRoot,
            leaf: data.withdrawalBlock.header.hashTreeRoot(),
            gI: _getHistoricalBlockRootGI(data.recentBlock.header.slot, data.withdrawalBlock.header.slot)
        });

        uint256 withdrawalAmount = _processWithdrawalProof({
            withdrawal: data.withdrawal,
            validator: data.validator,
            header: data.withdrawalBlock.header,
            nodeOperatorId: data.validator.nodeOperatorId,
            keyIndex: data.validator.keyIndex
        });

        MODULE.reportRegularWithdrawnValidator(
            WithdrawnValidatorInfo({
                nodeOperatorId: data.validator.nodeOperatorId,
                keyIndex: data.validator.keyIndex,
                exitBalance: withdrawalAmount
            })
        );
    }

    /// @inheritdoc IBaseVerifier
    function processBalanceProof(ProcessBalanceProofInput calldata data) external whenResumed {
        uint64 balanceGwei = _processRecentBalanceProof(data);

        ICSModule(address(MODULE)).reportValidatorBalance(
            data.validator.nodeOperatorId,
            data.validator.keyIndex,
            gweiToWei(balanceGwei)
        );
    }

    /// @inheritdoc IVerifier
    function processHistoricalBalanceProof(ProcessHistoricalBalanceProofInput calldata data) external whenResumed {
        if (data.recentBlock.header.slot < FIRST_SUPPORTED_SLOT) revert UnsupportedSlot(data.recentBlock.header.slot);
        if (data.historicalBlock.header.slot < FIRST_SUPPORTED_SLOT) {
            revert UnsupportedSlot(data.historicalBlock.header.slot);
        }

        {
            bytes32 trustedHeaderRoot = _getParentBlockRoot(data.recentBlock.rootsTimestamp);
            if (trustedHeaderRoot != data.recentBlock.header.hashTreeRoot()) revert InvalidBlockHeader();
        }

        SSZ.verifyProof({
            proof: data.historicalBlock.proof,
            root: data.recentBlock.header.stateRoot,
            leaf: data.historicalBlock.header.hashTreeRoot(),
            gI: _getHistoricalBlockRootGI(data.recentBlock.header.slot, data.historicalBlock.header.slot)
        });

        uint64 balanceGwei = _processBalanceProof(
            data.validator,
            data.balance,
            data.historicalBlock.header.stateRoot,
            data.historicalBlock.header.slot
        );

        ICSModule(address(MODULE)).reportValidatorBalance(
            data.validator.nodeOperatorId,
            data.validator.keyIndex,
            gweiToWei(balanceGwei)
        );
    }

    /// @dev `header` MUST be trusted at this point.
    function _processWithdrawalProof(
        WithdrawalWitness calldata withdrawal,
        ValidatorWitness calldata validator,
        BeaconBlockHeader calldata header,
        uint256 nodeOperatorId,
        uint256 keyIndex
    ) internal view returns (uint256 withdrawalAmount) {
        if (validator.object.withdrawalCredentials != WITHDRAWAL_CREDENTIALS) {
            revert InvalidWithdrawalCredentials();
        }
        if (withdrawal.object.withdrawalAddress != WITHDRAWAL_ADDRESS) {
            revert InvalidWithdrawalAddress();
        }

        if (validator.object.slashed) revert ValidatorIsSlashed();
        if (_computeEpochAtSlot(header.slot) < validator.object.withdrawableEpoch) revert ValidatorIsNotWithdrawable();
        if (withdrawal.object.validatorIndex != validator.index) revert InvalidValidatorIndex();

        uint256 expectedBalance = ICSModule(address(MODULE)).getKeyConfirmedBalances(nodeOperatorId, keyIndex, 1)[0] +
            ValidatorBalanceLimits.MIN_ACTIVATION_BALANCE;
        withdrawalAmount = withdrawal.object.amountWei();
        if (withdrawalAmount < (expectedBalance * MIN_WITHDRAWAL_RATIO) / MAX_BP) revert PartialWithdrawal();

        SSZ.verifyProof({
            proof: validator.proof,
            root: header.stateRoot,
            leaf: validator.object.hashTreeRoot(),
            gI: _getValidatorGI(validator.index, header.slot)
        });

        SSZ.verifyProof({
            proof: withdrawal.proof,
            root: header.stateRoot,
            leaf: withdrawal.object.hashTreeRoot(),
            gI: _getWithdrawalGI(withdrawal.offset, header.slot)
        });
    }
}
