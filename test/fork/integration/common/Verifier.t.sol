// SPDX-FileCopyrightText: 2026 Lido <info@lido.fi>
// SPDX-License-Identifier: GPL-3.0

pragma solidity 0.8.33;

import { ExitStatus } from "../../../../src/interfaces/IBaseModule.sol";
import { ICSModule } from "../../../../src/interfaces/ICSModule.sol";
import { CuratedVerifier } from "../../../../src/CuratedVerifier.sol";
import { CSVerifier } from "../../../../src/CSVerifier.sol";
import { ValidatorBalanceLimits } from "../../../../src/lib/ValidatorBalanceLimits.sol";

import { BaseVerifierProofs } from "../../../helpers/BaseVerifierProofs.sol";
import { CuratedVerifierProofs } from "../../../helpers/CuratedVerifierProofs.sol";
import { CSVerifierProofs } from "../../../helpers/CSVerifierProofs.sol";
import { ModuleTypeBase, CSMIntegrationBase, CSM0x02IntegrationBase, CuratedIntegrationBase } from "./ModuleTypeBase.sol";

abstract contract VerifierIntegrationTestBase is ModuleTypeBase {
    function setUp() public {
        _setUpModule();
    }

    function test_processSlashedProof() public whenGloasVerifier {
        uint256 noId = integrationHelpers.addDepositedNodeOperator(nextAddress(), 1);

        _processSlashedProof(noId, 0);

        assertTrue(module.isValidatorSlashed(noId, 0));
    }

    function test_processExitProof() public whenGloasVerifier {
        uint256 noId = integrationHelpers.addDepositedNodeOperator(nextAddress(), 1);
        (uint256 exitedBefore, , ) = module.getStakingModuleSummary();

        verifier.processExitProof(BaseVerifierProofs.exitProof(verifier, noId, 0));

        (uint256 exitedAfter, , ) = module.getStakingModuleSummary();
        assertEq(exitedAfter, exitedBefore + 1, "module exited validators");
        assertEq(module.getNodeOperator(noId).totalExitedKeys, 1, "operator exited keys");
        assertEq(uint8(module.getKeyExitStatus(noId, 0)), uint8(ExitStatus.EXITED));
    }

    function test_processWithdrawalProof() public whenGloasVerifier {
        uint256 noId = integrationHelpers.addDepositedNodeOperator(nextAddress(), 1);

        _processWithdrawalProof(noId, 0);

        assertTrue(module.isValidatorWithdrawn(noId, 0));
        assertEq(module.getNodeOperator(noId).totalWithdrawnKeys, 1, "withdrawn keys");
    }

    function _processSlashedProof(uint256 noId, uint256 keyIndex) internal {
        verifier.processSlashedProof(BaseVerifierProofs.slashedProof(verifier, noId, keyIndex));
    }

    function _processWithdrawalProof(uint256 noId, uint256 keyIndex) internal virtual {
        CSVerifier fullWithdrawalVerifier = CSVerifier(address(verifier));
        fullWithdrawalVerifier.processWithdrawalProof(
            CSVerifierProofs.withdrawalProof(
                fullWithdrawalVerifier,
                noId,
                keyIndex,
                ValidatorBalanceLimits.MIN_ACTIVATION_BALANCE
            )
        );
    }
}

/// @dev Modules accept balance proofs only for 0x02 validators.
abstract contract VerifierBalanceIntegrationTestBase is VerifierIntegrationTestBase {
    function test_processBalanceProof() public whenGloasVerifier {
        uint256 noId = integrationHelpers.addDepositedNodeOperator(nextAddress(), 1);
        uint256 operatorBalanceBefore = module.getNodeOperatorBalance(noId);
        // Modules confirm the key balance above the activation balance.
        uint256 confirmed = 8 ether;
        uint256 balance = ValidatorBalanceLimits.MIN_ACTIVATION_BALANCE + confirmed;

        _processBalanceProof(noId, 0, balance);

        assertEq(module.getKeyAllocatedBalances(noId, 0, 1)[0], confirmed, "key allocated balance");
        assertEq(module.getNodeOperatorBalance(noId) - operatorBalanceBefore, confirmed, "operator balance");
    }

    function _processBalanceProof(uint256 noId, uint256 keyIndex, uint256 balance) internal virtual {
        verifier.processBalanceProof(BaseVerifierProofs.balanceProof(verifier, noId, keyIndex, balance));
        assertEq(
            ICSModule(address(module)).getKeyConfirmedBalances(noId, keyIndex, 1)[0],
            balance - ValidatorBalanceLimits.MIN_ACTIVATION_BALANCE,
            "key confirmed balance"
        );
    }
}

contract VerifierIntegrationTestCSM is VerifierIntegrationTestBase, CSMIntegrationBase {}

contract VerifierIntegrationTestCSM0x02 is VerifierBalanceIntegrationTestBase, CSM0x02IntegrationBase {}

/// @dev Curated verifies withdrawability and updates slot-ordered balances.
contract VerifierIntegrationTestCurated is VerifierBalanceIntegrationTestBase, CuratedIntegrationBase {
    /// @dev `CuratedVerifier` proves that the validator has reached the withdrawable epoch, not the withdrawal itself.
    function _processWithdrawalProof(uint256 noId, uint256 keyIndex) internal override {
        CuratedVerifier curatedVerifier = CuratedVerifier(address(verifier));
        curatedVerifier.processWithdrawnProof(CuratedVerifierProofs.withdrawnProof(curatedVerifier, noId, keyIndex));
    }

    /// @dev Curated keeps no confirmed balances, the allocated balance is checked by the base test.
    function _processBalanceProof(uint256 noId, uint256 keyIndex, uint256 balance) internal override {
        verifier.processBalanceProof(BaseVerifierProofs.balanceProof(verifier, noId, keyIndex, balance));
    }
}
