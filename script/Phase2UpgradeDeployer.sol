// SPDX-FileCopyrightText: 2026 Lido <info@lido.fi>
// SPDX-License-Identifier: GPL-3.0

pragma solidity 0.8.33;

import { Script } from "forge-std/Script.sol";
import { IAccessControlEnumerable } from "@openzeppelin/contracts/access/extensions/IAccessControlEnumerable.sol";

import { Accounting } from "../src/Accounting.sol";
import { Ejector } from "../src/Ejector.sol";
import { ExitPenalties } from "../src/ExitPenalties.sol";
import { ParametersRegistry } from "../src/ParametersRegistry.sol";
import { BaseVerifier } from "../src/abstract/BaseVerifier.sol";
import { ICircuitBreaker } from "../src/interfaces/ICircuitBreaker.sol";

import { DualGovernance } from "./utils/DualGovernance.sol";
import { Votes } from "./votes/Votes.sol";
import { Phase2Upgrade, ModuleUpgrade } from "./votes/Phase2Upgrade.sol";

/// @dev The deploy config values the Phase-2 upgrade of a module needs, whatever the module type.
struct Phase2UpgradeParams {
    address lidoLocator;
    address aragonAgent;
    address easyTrackEVMScriptExecutor;
    address circuitBreaker;
    address resealManager;
    address secondAdminAddress;
    uint256 minBondLockPeriod;
    uint256 maxBondLockPeriod;
    uint256 queueLowestPriority;
    uint256 slashingPenalty;
    uint256 livenessThreshold;
    uint256 consensusVersion;
}

/// @dev Deploys the Phase-2 implementations of a live module, its new Verifier and Ejector, and writes the
///      module section of the vote. The proxies are upgraded by the vote, the new contracts are handed to the Agent.
abstract contract Phase2UpgradeDeployer is Script {
    error ModuleMismatch(address actual, address expected);
    error UnexpectedRoleHolders(bytes32 role, uint256 count);
    error SecondAdminOnMainnet();

    /// @dev The role the Phase-2 module drops, revoked by the vote.
    bytes32 internal constant REPORT_SLASHED_WITHDRAWN_VALIDATORS_ROLE =
        keccak256("REPORT_SLASHED_WITHDRAWN_VALIDATORS_ROLE");

    function _deployModuleImpl(ModuleUpgrade memory u) internal virtual returns (address);

    function _deployVerifier(address module, address admin) internal virtual returns (address);

    /// @dev The section of the module in a vote file opened before keeps its previous Verifier and Ejector, so that a
    ///      redeploy before the vote replaces the new contracts only.
    function _deployModuleUpgrade(
        Phase2UpgradeParams memory p,
        string memory moduleKey,
        string memory artifact,
        string memory moduleName
    ) internal returns (ModuleUpgrade memory u, string memory vote, address deployer) {
        vote = Votes.open(Phase2Upgrade.NAME, DualGovernance.getTimelock(p.resealManager));
        address module = vm.parseJsonAddress(artifact, string.concat(".", moduleName));

        bool found;
        (found, u) = Phase2Upgrade.readModule(vm.readFile(vote), moduleKey);
        if (found && u.module != module) revert ModuleMismatch({ actual: u.module, expected: module });
        if (!found) {
            u.module = module;
            u.circuitBreaker = p.circuitBreaker;
            u.resealManager = p.resealManager;
            u.oldVerifier = vm.parseJsonAddress(artifact, ".Verifier");
            u.oldEjector = vm.parseJsonAddress(artifact, ".Ejector");
            u.verifierPauser = ICircuitBreaker(p.circuitBreaker).getPauser(u.oldVerifier);
            u.ejectorPauser = ICircuitBreaker(p.circuitBreaker).getPauser(u.oldEjector);
            u.slashedWithdrawnReporter = _slashedWithdrawnReporter(module, p.easyTrackEVMScriptExecutor);
        }
        u.parametersRegistry = vm.parseJsonAddress(artifact, ".ParametersRegistry");
        u.accounting = vm.parseJsonAddress(artifact, ".Accounting");
        u.feeOracle = vm.parseJsonAddress(artifact, ".FeeOracle");
        u.exitPenalties = vm.parseJsonAddress(artifact, ".ExitPenalties");
        u.strikes = vm.parseJsonAddress(artifact, ".ValidatorStrikes");
        u.slashingPenalty = p.slashingPenalty;
        u.livenessThreshold = p.livenessThreshold;
        u.consensusVersion = p.consensusVersion;

        vm.startBroadcast();
        (, deployer, ) = vm.readCallers();
        vm.label(deployer, "DEPLOYER");

        u.parametersRegistryImpl = address(new ParametersRegistry(p.queueLowestPriority));
        u.accountingImpl = address(
            new Accounting({
                lidoLocator: p.lidoLocator,
                module: u.module,
                feeDistributor: vm.parseJsonAddress(artifact, ".FeeDistributor"),
                minBondLockPeriod: p.minBondLockPeriod,
                maxBondLockPeriod: p.maxBondLockPeriod
            })
        );
        u.exitPenaltiesImpl = address(new ExitPenalties(u.module, u.strikes));
        u.moduleImpl = _deployModuleImpl(u);

        BaseVerifier verifier = BaseVerifier(_deployVerifier(u.module, deployer));
        Ejector ejector = new Ejector(u.module, u.strikes, deployer);
        u.newVerifier = address(verifier);
        u.newEjector = address(ejector);

        if (p.secondAdminAddress != address(0)) {
            if (block.chainid == 1) revert SecondAdminOnMainnet();
            verifier.grantRole(verifier.DEFAULT_ADMIN_ROLE(), p.secondAdminAddress);
            ejector.grantRole(ejector.DEFAULT_ADMIN_ROLE(), p.secondAdminAddress);
        }

        verifier.grantRole(verifier.PAUSE_ROLE(), p.resealManager);
        verifier.grantRole(verifier.RESUME_ROLE(), p.resealManager);
        verifier.grantRole(verifier.PAUSE_ROLE(), p.circuitBreaker);
        verifier.grantRole(verifier.DEFAULT_ADMIN_ROLE(), p.aragonAgent);
        verifier.revokeRole(verifier.DEFAULT_ADMIN_ROLE(), deployer);

        ejector.grantRole(ejector.PAUSE_ROLE(), p.resealManager);
        ejector.grantRole(ejector.RESUME_ROLE(), p.resealManager);
        ejector.grantRole(ejector.PAUSE_ROLE(), p.circuitBreaker);
        ejector.grantRole(ejector.DEFAULT_ADMIN_ROLE(), p.aragonAgent);
        ejector.revokeRole(ejector.DEFAULT_ADMIN_ROLE(), deployer);

        vm.stopBroadcast();
    }

    /// @dev Points the artifact at the contracts the module runs once the vote is executed, and adds the
    ///      parameters of the vote and the new Verifier to the deploy params under `paramsKey`.
    function _writeModuleArtifact(
        string memory path,
        string memory moduleName,
        string memory paramsKey,
        ModuleUpgrade memory u,
        uint256 verifierGloasSlot,
        string memory gitRef
    ) internal {
        // writeJson with a key only upserts that key, leaving the rest of the file intact
        vm.writeJson(vm.toString(u.moduleImpl), path, string.concat(".", moduleName, "Impl"));
        vm.writeJson(vm.toString(u.parametersRegistryImpl), path, ".ParametersRegistryImpl");
        vm.writeJson(vm.toString(u.accountingImpl), path, ".AccountingImpl");
        vm.writeJson(vm.toString(u.exitPenaltiesImpl), path, ".ExitPenaltiesImpl");
        vm.writeJson(vm.toString(u.newVerifier), path, ".Verifier");
        vm.writeJson(vm.toString(u.newEjector), path, ".Ejector");
        vm.writeJson(string.concat('"', gitRef, '"'), path, ".git-ref");
        vm.writeJson(vm.toString(u.slashingPenalty), path, string.concat(".", paramsKey, ".defaultSlashingPenalty"));
        vm.writeJson(vm.toString(u.consensusVersion), path, string.concat(".", paramsKey, ".consensusVersion"));
        // A string, since the value of an unscheduled fork does not fit a JSON number.
        vm.writeJson(
            string.concat('"', vm.toString(verifierGloasSlot), '"'),
            path,
            string.concat(".", paramsKey, ".verifierGloasSlot")
        );
        vm.writeJson(
            vm.toString(u.livenessThreshold),
            path,
            string.concat(".", paramsKey, ".defaultLivenessThresholdBP")
        );
    }

    /// @dev The role is expected to be held by Easy Track alone, or by no one.
    function _slashedWithdrawnReporter(address module, address easyTrack) internal view returns (address) {
        IAccessControlEnumerable roles = IAccessControlEnumerable(module);
        uint256 count = roles.getRoleMemberCount(REPORT_SLASHED_WITHDRAWN_VALIDATORS_ROLE);
        if (count == 0) return address(0);
        address holder = roles.getRoleMember(REPORT_SLASHED_WITHDRAWN_VALIDATORS_ROLE, 0);
        if (count != 1 || holder != easyTrack) {
            revert UnexpectedRoleHolders(REPORT_SLASHED_WITHDRAWN_VALIDATORS_ROLE, count);
        }
        return holder;
    }
}
