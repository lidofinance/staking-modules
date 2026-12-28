// SPDX-FileCopyrightText: 2026 Lido <info@lido.fi>
// SPDX-License-Identifier: GPL-3.0

pragma solidity 0.8.33;

import { DeployCSM0x02Base } from "./DeployCSM0x02Base.s.sol";
import { CSModule } from "../../src/CSModule.sol";
import { CSVerifier } from "../../src/CSVerifier.sol";
import { ILidoLocator } from "../../src/interfaces/ILidoLocator.sol";
import { Slot } from "../../src/lib/Types.sol";

import { Phase2UpgradeDeployer, Phase2UpgradeParams } from "../Phase2UpgradeDeployer.sol";
import { Phase2Upgrade, ModuleUpgrade } from "../votes/Phase2Upgrade.sol";

/// @dev Deploys the Phase-2 upgrade of the live CSM 0x02, the artifact in `DEPLOY_CONFIG` and the vote in `VOTES_DIR`.
abstract contract DeployCSM0x02Phase2UpgradeBase is DeployCSM0x02Base, Phase2UpgradeDeployer {
    string internal constant MODULE_KEY = "csm0x02";
    string internal constant MODULE_NAME = "CSModule";

    function deployUpgrade(string memory _gitRef) external {
        gitRef = _gitRef;
        if (chainId != block.chainid) revert ChainIdMismatch({ actual: block.chainid, expected: chainId });

        string memory path = vm.envString("DEPLOY_CONFIG");
        (ModuleUpgrade memory u, string memory vote, ) = _deployModuleUpgrade(
            _phase2UpgradeParams(),
            MODULE_KEY,
            vm.readFile(path),
            MODULE_NAME
        );

        _writeModuleArtifact(path, MODULE_NAME, "DeployParams", u, config.verifierGloasSlot, gitRef);
        Phase2Upgrade.writeModule(vote, MODULE_KEY, u);
    }

    function _deployModuleImpl(ModuleUpgrade memory u) internal override returns (address) {
        return
            address(
                new CSModule({
                    moduleType: config.moduleType,
                    lidoLocator: config.lidoLocatorAddress,
                    parametersRegistry: u.parametersRegistry,
                    accounting: u.accounting,
                    exitPenalties: u.exitPenalties
                })
            );
    }

    function _deployVerifier(address module, address admin) internal override returns (address) {
        return
            address(
                new CSVerifier({
                    withdrawalAddress: ILidoLocator(config.lidoLocatorAddress).withdrawalVault(),
                    module: module,
                    slotsPerEpoch: uint64(config.slotsPerEpoch),
                    secondsPerSlot: uint64(config.secondsPerSlot),
                    gloasSlot: Slot.wrap(uint64(config.verifierGloasSlot)),
                    capellaSlot: Slot.wrap(uint64(config.capellaSlot)),
                    minWithdrawalRatio: config.minWithdrawalRatio,
                    admin: admin
                })
            );
    }

    function _phase2UpgradeParams() internal view returns (Phase2UpgradeParams memory) {
        return
            Phase2UpgradeParams({
                lidoLocator: config.lidoLocatorAddress,
                aragonAgent: config.aragonAgent,
                easyTrackEVMScriptExecutor: config.easyTrackEVMScriptExecutor,
                circuitBreaker: config.circuitBreaker,
                resealManager: config.resealManager,
                secondAdminAddress: config.secondAdminAddress,
                minBondLockPeriod: config.minBondLockPeriod,
                maxBondLockPeriod: config.maxBondLockPeriod,
                queueLowestPriority: config.queueLowestPriority,
                slashingPenalty: config.defaultSlashingPenalty,
                livenessThreshold: config.defaultLivenessThresholdBP,
                consensusVersion: config.consensusVersion
            });
    }
}
