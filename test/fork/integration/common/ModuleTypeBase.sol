// SPDX-FileCopyrightText: 2026 Lido <info@lido.fi>
// SPDX-License-Identifier: GPL-3.0

pragma solidity 0.8.33;

import { DeploymentFixtures, IForkIntegrationHelpers, CSMIntegrationHelpers, CuratedIntegrationHelpers } from "../../../helpers/Fixtures.sol";
import { Utilities } from "../../../helpers/Utilities.sol";
import { InvariantAsserts } from "../../../helpers/InvariantAsserts.sol";
import { BeaconProofs } from "../../../helpers/BeaconProofs.sol";

abstract contract ModuleTypeBase is DeploymentFixtures, Utilities, InvariantAsserts {
    uint256 private constant MIN_STAKING_ROUTER_VERSION_WITHOUT_EXIT_HOOK = 5;

    IForkIntegrationHelpers internal integrationHelpers;

    /// @dev Proofs built by `test/helpers/*Proofs.sol` follow the interface of the Gloas verifiers and the Gloas state
    ///      layout.
    modifier whenGloasVerifier() {
        try verifier.GI_BLOCK_ROOTS() {} catch {
            vm.skip(true, "Gloas verifier is not deployed");
        }
        vm.skip(
            verifier.FIRST_SUPPORTED_SLOT().unwrap() == BeaconProofs.GLOAS_NOT_SCHEDULED,
            "Gloas fork is not scheduled"
        );
        _;
    }

    function _setUpModule() internal virtual;

    function _assertModuleEnqueuedCount() internal virtual;

    function _forkAndInitialize() internal {
        Env memory env = envVars();
        vm.createSelectFork(env.RPC_URL);
        initializeFromDeployment();
    }

    function _skipOnLegacyRouter() internal {
        vm.skip(
            stakingRouter.getContractVersion() < MIN_STAKING_ROUTER_VERSION_WITHOUT_EXIT_HOOK,
            "Requires StakingRouter without onValidatorExitTriggered module hook"
        );
    }
}

abstract contract CSMIntegrationBase is ModuleTypeBase {
    function _setUpModule() internal override {
        _forkAndInitialize();
        if (moduleType != ModuleType.Community) vm.skip(true, "Integration suite requires Community module type");
        integrationHelpers = new CSMIntegrationHelpers(module, accounting, stakingRouter, permissionlessGate);
    }

    function _assertModuleEnqueuedCount() internal override {
        assertModuleEnqueuedCount(module);
    }
}

abstract contract CSM0x02IntegrationBase is ModuleTypeBase {
    function _setUpModule() internal override {
        _forkAndInitialize();
        if (moduleType != ModuleType.Community0x02) {
            vm.skip(true, "Integration suite requires Community0x02 module type");
        }
        integrationHelpers = new CSMIntegrationHelpers(module, accounting, stakingRouter, permissionlessGate);
    }

    function _assertModuleEnqueuedCount() internal override {
        assertModuleEnqueuedCount(module);
    }
}

abstract contract CuratedIntegrationBase is ModuleTypeBase {
    function _setUpModule() internal override {
        _forkAndInitialize();
        if (moduleType != ModuleType.Curated) vm.skip(true, "Integration suite requires Curated module type");
        integrationHelpers = new CuratedIntegrationHelpers(module, accounting, stakingRouter, curatedGates);
    }

    function _assertModuleEnqueuedCount() internal override {}
}
