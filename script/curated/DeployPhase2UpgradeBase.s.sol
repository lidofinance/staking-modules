// SPDX-FileCopyrightText: 2026 Lido <info@lido.fi>
// SPDX-License-Identifier: GPL-3.0

pragma solidity 0.8.33;

import { DeployBase } from "./DeployBase.s.sol";
import { CuratedModule } from "../../src/CuratedModule.sol";
import { CuratedVerifier } from "../../src/CuratedVerifier.sol";
import { MetaRegistry } from "../../src/MetaRegistry.sol";
import { NodeOperatorStrikes } from "../../src/NodeOperatorStrikes.sol";
import { ILidoLocator } from "../../src/interfaces/ILidoLocator.sol";
import { Slot } from "../../src/lib/Types.sol";
import { OssifiableProxy } from "../../src/lib/proxy/OssifiableProxy.sol";

import { JsonBindings } from "../utils/JsonBindings.sol";
import { Phase2UpgradeDeployer, Phase2UpgradeParams } from "../Phase2UpgradeDeployer.sol";
import { Phase2Upgrade, ModuleUpgrade, MetaRegistryUpgrade } from "../votes/Phase2Upgrade.sol";

/// @dev Deploys the Phase-2 upgrade of the live Curated module, the artifact in `DEPLOY_CONFIG` and the vote in
///      `VOTES_DIR`. NodeOperatorStrikes is deployed initialized and handed to the Agent, the vote adds it to
///      MetaRegistry. The other weight boost providers are not part of the upgrade.
abstract contract DeployPhase2UpgradeBase is DeployBase, Phase2UpgradeDeployer {
    string internal constant MODULE_KEY = "curated";
    string internal constant MODULE_NAME = "CuratedModule";

    function deployUpgrade(string memory _gitRef) external {
        gitRef = _gitRef;
        if (chainId != block.chainid) revert ChainIdMismatch({ actual: block.chainid, expected: chainId });

        string memory path = vm.envString("DEPLOY_CONFIG");
        string memory artifact = vm.readFile(path);
        metaRegistry = MetaRegistry(vm.parseJsonAddress(artifact, ".MetaRegistry"));

        (ModuleUpgrade memory u, string memory vote, address d) = _deployModuleUpgrade(
            _phase2UpgradeParams(),
            MODULE_KEY,
            artifact,
            MODULE_NAME
        );
        deployer = d;
        curatedModule = CuratedModule(u.module);

        vm.startBroadcast();
        MetaRegistryUpgrade memory m = _deployMetaRegistryUpgrade();
        vm.stopBroadcast();

        _writeModuleArtifact(path, MODULE_NAME, "CuratedDeployParams", u, config.verifierGloasSlot, gitRef);
        _writeMetaRegistryArtifact(path, m);
        Phase2Upgrade.writeModule(vote, MODULE_KEY, u);
        Phase2Upgrade.writeMetaRegistry(vote, m);
    }

    function _deployModuleImpl(ModuleUpgrade memory u) internal override returns (address) {
        return
            address(
                new CuratedModule({
                    moduleType: config.moduleType,
                    lidoLocator: config.lidoLocatorAddress,
                    parametersRegistry: u.parametersRegistry,
                    accounting: u.accounting,
                    exitPenalties: u.exitPenalties,
                    metaRegistry: address(metaRegistry)
                })
            );
    }

    function _deployVerifier(address module, address admin) internal override returns (address) {
        return
            address(
                new CuratedVerifier({
                    withdrawalAddress: ILidoLocator(config.lidoLocatorAddress).withdrawalVault(),
                    module: module,
                    slotsPerEpoch: uint64(config.slotsPerEpoch),
                    secondsPerSlot: uint64(config.secondsPerSlot),
                    gloasSlot: Slot.wrap(uint64(config.verifierGloasSlot)),
                    capellaSlot: Slot.wrap(uint64(config.capellaSlot)),
                    admin: admin
                })
            );
    }

    function _deployMetaRegistryUpgrade() internal returns (MetaRegistryUpgrade memory m) {
        m.metaRegistry = address(metaRegistry);
        m.metaRegistryImpl = address(new MetaRegistry({ module: address(curatedModule) }));

        NodeOperatorStrikes nodeOperatorStrikesImpl = new NodeOperatorStrikes({ module: address(curatedModule) });
        nodeOperatorStrikes = NodeOperatorStrikes(
            _deployProxy(
                config.proxyAdmin,
                address(nodeOperatorStrikesImpl),
                abi.encodeCall(NodeOperatorStrikes.initialize, (deployer, config.nodeOperatorStrikesConfig.thresholds))
            )
        );
        m.nodeOperatorStrikes = address(nodeOperatorStrikes);

        nodeOperatorStrikes.grantRole(
            nodeOperatorStrikes.STRIKES_COMMITTEE_ROLE(),
            config.nodeOperatorStrikesConfig.committee
        );
        if (config.secondAdminAddress != address(0)) {
            if (config.secondAdminAddress == deployer) revert InvalidSecondAdmin();
            if (block.chainid == 1) revert CannotBeUsedInMainnet();
            nodeOperatorStrikes.grantRole(nodeOperatorStrikes.DEFAULT_ADMIN_ROLE(), config.secondAdminAddress);
        }
        nodeOperatorStrikes.grantRole(nodeOperatorStrikes.DEFAULT_ADMIN_ROLE(), config.aragonAgent);
        nodeOperatorStrikes.revokeRole(nodeOperatorStrikes.DEFAULT_ADMIN_ROLE(), deployer);
    }

    function _writeMetaRegistryArtifact(string memory path, MetaRegistryUpgrade memory m) internal {
        vm.writeJson(
            JsonBindings.serialize(config.nodeOperatorStrikesConfig),
            path,
            ".CuratedDeployParams.nodeOperatorStrikesConfig"
        );
        vm.writeJson(vm.toString(m.metaRegistryImpl), path, ".MetaRegistryImpl");
        vm.writeJson(vm.toString(m.nodeOperatorStrikes), path, ".NodeOperatorStrikes");
        vm.writeJson(
            vm.toString(OssifiableProxy(payable(m.nodeOperatorStrikes)).proxy__getImplementation()),
            path,
            ".NodeOperatorStrikesImpl"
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
