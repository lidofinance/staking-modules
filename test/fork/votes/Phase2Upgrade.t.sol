// SPDX-FileCopyrightText: 2026 Lido <info@lido.fi>
// SPDX-License-Identifier: GPL-3.0

pragma solidity 0.8.33;

import { Initializable } from "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";

import { BaseModule } from "../../../src/abstract/BaseModule.sol";
import { Ejector } from "../../../src/Ejector.sol";
import { ICSModule } from "../../../src/interfaces/ICSModule.sol";
import { ICuratedModule } from "../../../src/interfaces/ICuratedModule.sol";
import { IMetaRegistry } from "../../../src/interfaces/IMetaRegistry.sol";
import { NodeOperator } from "../../../src/interfaces/IBaseModule.sol";
import { OssifiableProxy } from "../../../src/lib/proxy/OssifiableProxy.sol";
import { Phase2Upgrade, ModuleUpgrade, MetaRegistryUpgrade } from "../../../script/votes/Phase2Upgrade.sol";
import { VoteTestBase } from "./VoteTestBase.sol";

contract Phase2UpgradeVoteTest is VoteTestBase {
    bytes32 internal constant REPORT_SLASHED_WITHDRAWN_VALIDATORS_ROLE =
        keccak256("REPORT_SLASHED_WITHDRAWN_VALIDATORS_ROLE");

    ModuleUpgrade internal u;
    bool internal curated;

    function setUp() public {
        string memory json = _setUpVote(Phase2Upgrade.NAME);
        string memory moduleKey = _moduleKey();
        (bool found, ModuleUpgrade memory upgrade) = Phase2Upgrade.readModule(json, moduleKey);
        vm.skip(!found, string.concat("No Phase-2 upgrade for ", moduleKey));
        u = upgrade;
        curated = moduleType == ModuleType.Curated;
    }

    function test_upgradeMatchesDeployment() public view {
        assertEq(u.module, address(module), "module");
        assertEq(u.moduleImpl, address(moduleImpl), "moduleImpl");
        assertEq(u.parametersRegistry, address(parametersRegistry), "parametersRegistry");
        assertEq(u.parametersRegistryImpl, address(parametersRegistryImpl), "parametersRegistryImpl");
        assertEq(u.accounting, address(accounting), "accounting");
        assertEq(u.accountingImpl, address(accountingImpl), "accountingImpl");
        assertEq(u.feeOracle, address(oracle), "feeOracle");
        assertEq(u.exitPenalties, address(exitPenalties), "exitPenalties");
        assertEq(u.exitPenaltiesImpl, address(exitPenaltiesImpl), "exitPenaltiesImpl");
        assertEq(u.strikes, address(strikes), "strikes");
        assertEq(u.circuitBreaker, address(circuitBreaker), "circuitBreaker");
        assertEq(u.newVerifier, address(verifier), "newVerifier");
        assertEq(u.newEjector, address(ejector), "newEjector");
        assertEq(address(verifier.MODULE()), u.module, "newVerifier module");
        assertEq(address(ejector.MODULE()), u.module, "newEjector module");
        assertEq(ejector.STRIKES(), u.strikes, "newEjector strikes");
    }

    function test_versions_beforeVote() public {
        _selectBeforeVote();
        assertEq(module.getInitializedVersion(), curated ? 2 : 3, "module");
        assertEq(parametersRegistry.getInitializedVersion(), 3, "parametersRegistry");
    }

    function test_implementations_afterVote() public view {
        _assertImplementation(u.module, u.moduleImpl, "module");
        _assertImplementation(u.parametersRegistry, u.parametersRegistryImpl, "parametersRegistry");
        _assertImplementation(u.accounting, u.accountingImpl, "accounting");
        _assertImplementation(u.exitPenalties, u.exitPenaltiesImpl, "exitPenalties");
    }

    function test_versions_afterVote() public view {
        assertEq(module.getInitializedVersion(), curated ? 3 : 4, "module");
        assertEq(parametersRegistry.getInitializedVersion(), 4, "parametersRegistry");
        assertEq(accounting.getInitializedVersion(), 3, "accounting");
    }

    function test_finalizersConsumed_afterVote() public {
        vm.expectRevert(Initializable.InvalidInitialization.selector);
        if (curated) {
            ICuratedModule(address(module)).finalizeUpgradeV3();
        } else {
            ICSModule(address(module)).finalizeUpgradeV4();
        }

        vm.expectRevert(Initializable.InvalidInitialization.selector);
        parametersRegistry.finalizeUpgradeV4(u.slashingPenalty, u.livenessThreshold);
    }

    function test_parametersRegistryDefaults_afterVote() public view {
        assertEq(parametersRegistry.defaultSlashingPenalty(), u.slashingPenalty, "slashingPenalty");
        assertEq(parametersRegistry.defaultLivenessThreshold(), u.livenessThreshold, "livenessThreshold");
    }

    function test_consensusVersion_beforeVote() public {
        _selectBeforeVote();
        assertLt(oracle.getConsensusVersion(), u.consensusVersion, "consensusVersion");
    }

    function test_consensusVersion_afterVote() public view {
        assertEq(oracle.getConsensusVersion(), u.consensusVersion, "consensusVersion");
        assertEq(oracle.getRoleMemberCount(oracle.MANAGE_CONSENSUS_VERSION_ROLE()), 0, "role holders");
    }

    function test_exitedKeysMigrated_afterVote() public view {
        uint256 count = module.getNodeOperatorsCount();
        uint256 withdrawn;
        for (uint256 id; id < count; ++id) {
            NodeOperator memory no = module.getNodeOperator(id);
            assertEq(no.totalExitedKeys, no.totalWithdrawnKeys, "totalExitedKeys");
            withdrawn += no.totalWithdrawnKeys;
        }
        (uint256 totalExited, , ) = module.getStakingModuleSummary();
        assertEq(totalExited, withdrawn, "totalExitedValidators");
    }

    function test_depositedKeysKept_afterVote() public {
        (, uint256 depositedAfter, ) = module.getStakingModuleSummary();
        uint256 operatorsAfter = module.getNodeOperatorsCount();
        _selectBeforeVote();
        (, uint256 depositedBefore, ) = module.getStakingModuleSummary();
        assertEq(depositedAfter, depositedBefore, "totalDepositedValidators");
        assertEq(operatorsAfter, module.getNodeOperatorsCount(), "nodeOperatorsCount");
    }

    function test_immutablesKept_afterVote() public {
        bytes32 moduleTypeAfter = module.getType();
        address accountingAfter = address(module.ACCOUNTING());
        address registryAfter = address(module.PARAMETERS_REGISTRY());
        address locatorAfter = address(module.LIDO_LOCATOR());
        uint256 minLockAfter = accounting.MIN_BOND_LOCK_PERIOD();
        uint256 maxLockAfter = accounting.MAX_BOND_LOCK_PERIOD();
        uint256 secondsPerSlotAfter = oracle.SECONDS_PER_SLOT();
        uint256 genesisTimeAfter = oracle.GENESIS_TIME();

        _selectBeforeVote();
        assertEq(moduleTypeAfter, module.getType(), "module type");
        assertEq(accountingAfter, address(module.ACCOUNTING()), "module accounting");
        assertEq(registryAfter, address(module.PARAMETERS_REGISTRY()), "module parameters registry");
        assertEq(locatorAfter, address(module.LIDO_LOCATOR()), "module locator");
        assertEq(minLockAfter, accounting.MIN_BOND_LOCK_PERIOD(), "min bond lock period");
        assertEq(maxLockAfter, accounting.MAX_BOND_LOCK_PERIOD(), "max bond lock period");
        assertEq(secondsPerSlotAfter, oracle.SECONDS_PER_SLOT(), "seconds per slot");
        assertEq(genesisTimeAfter, oracle.GENESIS_TIME(), "genesis time");
    }

    function test_verifierRoles_beforeVote() public {
        _selectBeforeVote();
        _assertOnlyVerifier(u.oldVerifier);
    }

    function test_verifierRoles_afterVote() public view {
        _assertOnlyVerifier(u.newVerifier);
    }

    function test_ejector_beforeVote() public {
        _selectBeforeVote();
        assertEq(address(strikes.ejector()), u.oldEjector, "ejector");
    }

    function test_ejector_afterVote() public view {
        assertEq(address(strikes.ejector()), u.newEjector, "ejector");
    }

    function test_pausers_beforeVote() public {
        _selectBeforeVote();
        assertEq(circuitBreaker.getPauser(u.oldVerifier), u.verifierPauser, "old Verifier");
        assertEq(circuitBreaker.getPauser(u.oldEjector), u.ejectorPauser, "old Ejector");
        assertEq(circuitBreaker.getPauser(u.newVerifier), address(0), "new Verifier");
        assertEq(circuitBreaker.getPauser(u.newEjector), address(0), "new Ejector");
    }

    function test_pausers_afterVote() public view {
        assertEq(circuitBreaker.getPauser(u.newVerifier), u.verifierPauser, "new Verifier");
        assertEq(circuitBreaker.getPauser(u.newEjector), u.ejectorPauser, "new Ejector");
        assertEq(circuitBreaker.getPauser(u.oldVerifier), address(0), "old Verifier");
        assertEq(circuitBreaker.getPauser(u.oldEjector), address(0), "old Ejector");
    }

    function test_oldContractsResealRoles_afterVote() public view {
        _assertNoResealRoles(u.oldVerifier, "old Verifier");
        _assertNoResealRoles(u.oldEjector, "old Ejector");
    }

    function test_newContractsRoles() public view {
        _assertPausableRoles(u.newVerifier, "new Verifier");
        _assertPausableRoles(u.newEjector, "new Ejector");
    }

    function test_slashedWithdrawnRole_beforeVote() public {
        _selectBeforeVote();
        if (u.slashedWithdrawnReporter == address(0)) {
            assertEq(module.getRoleMemberCount(REPORT_SLASHED_WITHDRAWN_VALIDATORS_ROLE), 0, "holders");
            return;
        }
        assertTrue(module.hasRole(REPORT_SLASHED_WITHDRAWN_VALIDATORS_ROLE, u.slashedWithdrawnReporter), "reporter");
    }

    function test_slashedWithdrawnRole_afterVote() public view {
        assertEq(module.getRoleMemberCount(REPORT_SLASHED_WITHDRAWN_VALIDATORS_ROLE), 0, "holders");
    }

    function _assertImplementation(address proxy, address impl, string memory name) internal view {
        assertEq(OssifiableProxy(payable(proxy)).proxy__getImplementation(), impl, name);
    }

    function _assertOnlyVerifier(address account) internal view {
        BaseModule m = BaseModule(u.module);
        bytes32 verifierRole = m.VERIFIER_ROLE();
        bytes32 reportRole = m.REPORT_REGULAR_WITHDRAWN_VALIDATORS_ROLE();
        assertEq(m.getRoleMemberCount(verifierRole), 1, "VERIFIER_ROLE holders");
        assertEq(m.getRoleMember(verifierRole, 0), account, "VERIFIER_ROLE");
        assertEq(m.getRoleMemberCount(reportRole), 1, "REPORT_REGULAR_WITHDRAWN_VALIDATORS_ROLE holders");
        assertEq(m.getRoleMember(reportRole, 0), account, "REPORT_REGULAR_WITHDRAWN_VALIDATORS_ROLE");
    }

    function _assertNoResealRoles(address target, string memory name) internal view {
        // The Verifier and the Ejector share the access control interface and the pause roles.
        Ejector p = Ejector(payable(target));
        assertFalse(p.hasRole(p.PAUSE_ROLE(), u.resealManager), string.concat(name, " PAUSE_ROLE"));
        assertFalse(p.hasRole(p.RESUME_ROLE(), u.resealManager), string.concat(name, " RESUME_ROLE"));
    }

    function _assertPausableRoles(address target, string memory name) internal view {
        // The Verifier and the Ejector share the access control interface and the pause roles.
        Ejector p = Ejector(payable(target));
        address agent = BaseModule(u.module).getRoleMember(BaseModule(u.module).DEFAULT_ADMIN_ROLE(), 0);
        assertTrue(p.hasRole(p.DEFAULT_ADMIN_ROLE(), agent), string.concat(name, " DEFAULT_ADMIN_ROLE"));
        assertTrue(p.hasRole(p.PAUSE_ROLE(), u.resealManager), string.concat(name, " PAUSE_ROLE reseal"));
        assertTrue(p.hasRole(p.PAUSE_ROLE(), u.circuitBreaker), string.concat(name, " PAUSE_ROLE circuit breaker"));
        assertTrue(p.hasRole(p.RESUME_ROLE(), u.resealManager), string.concat(name, " RESUME_ROLE"));
        assertEq(p.getRoleMemberCount(p.PAUSE_ROLE()), 2, string.concat(name, " PAUSE_ROLE holders"));
        assertEq(p.getRoleMemberCount(p.RESUME_ROLE()), 1, string.concat(name, " RESUME_ROLE holders"));
    }
}

contract Phase2UpgradeCuratedVoteTest is VoteTestBase {
    MetaRegistryUpgrade internal m;

    function setUp() public {
        string memory json = _setUpVote(Phase2Upgrade.NAME);
        vm.skip(moduleType != ModuleType.Curated, "Not the Curated module");
        (bool found, MetaRegistryUpgrade memory upgrade) = Phase2Upgrade.readMetaRegistry(json);
        vm.skip(!found, "No MetaRegistry upgrade");
        m = upgrade;
    }

    function test_upgradeMatchesDeployment() public view {
        assertEq(m.metaRegistry, address(metaRegistry), "metaRegistry");
        assertEq(m.nodeOperatorStrikes, address(nodeOperatorStrikes), "nodeOperatorStrikes");
        assertEq(address(nodeOperatorStrikes.MODULE()), address(curatedModule), "nodeOperatorStrikes module");
    }

    function test_metaRegistryImplementation_afterVote() public view {
        assertEq(
            OssifiableProxy(payable(m.metaRegistry)).proxy__getImplementation(),
            m.metaRegistryImpl,
            "metaRegistry"
        );
        assertEq(metaRegistry.getInitializedVersion(), 1, "version");
    }

    function test_weightBoostProviders_beforeVote() public {
        _selectBeforeVote();
        // The live MetaRegistry has no weight boost providers.
        vm.expectRevert();
        metaRegistry.getWeightBoostProviders();
    }

    function test_weightBoostProviders_afterVote() public view {
        IMetaRegistry.WeightBoostProviderEntry[] memory providers = metaRegistry.getWeightBoostProviders();
        assertEq(providers.length, 1, "providers");
        assertEq(address(providers[0].provider), m.nodeOperatorStrikes, "provider");
        assertEq(uint256(providers[0].mode), uint256(IMetaRegistry.WeightBoostProviderMode.PerNodeOperator), "mode");
    }

    function test_nodeOperatorStrikes() public view {
        address agent = curatedModule.getRoleMember(curatedModule.DEFAULT_ADMIN_ROLE(), 0);
        OssifiableProxy proxy = OssifiableProxy(payable(m.nodeOperatorStrikes));
        assertEq(proxy.proxy__getAdmin(), agent, "proxy admin");
        assertEq(proxy.proxy__getImplementation(), address(nodeOperatorStrikesImpl), "implementation");
        assertEq(nodeOperatorStrikes.getInitializedVersion(), 1, "version");
        assertTrue(nodeOperatorStrikes.hasRole(nodeOperatorStrikes.DEFAULT_ADMIN_ROLE(), agent), "admin");
        assertEq(nodeOperatorStrikes.getRoleMemberCount(nodeOperatorStrikes.STRIKES_COMMITTEE_ROLE()), 1, "committee");
    }
}
