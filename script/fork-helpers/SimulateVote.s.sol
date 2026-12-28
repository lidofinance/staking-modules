// SPDX-FileCopyrightText: 2026 Lido <info@lido.fi>
// SPDX-License-Identifier: GPL-3.0

pragma solidity 0.8.33;

import { Math } from "@openzeppelin/contracts/utils/math/Math.sol";
import { Script } from "forge-std/Script.sol";
import { console } from "forge-std/console.sol";

import { IStakingRouter } from "../../src/interfaces/IStakingRouter.sol";
import { IBurner } from "../../src/interfaces/IBurner.sol";
import { ICircuitBreaker } from "../../src/interfaces/ICircuitBreaker.sol";
import { IMetaRegistry } from "../../src/interfaces/IMetaRegistry.sol";
import { ICSModule } from "../../src/interfaces/ICSModule.sol";
import { ICuratedModule } from "../../src/interfaces/ICuratedModule.sol";
import { IValidatorStrikes } from "../../src/interfaces/IValidatorStrikes.sol";
import { BaseModule } from "../../src/abstract/BaseModule.sol";
import { BaseVerifier } from "../../src/abstract/BaseVerifier.sol";
import { Ejector } from "../../src/Ejector.sol";
import { FeeOracle } from "../../src/FeeOracle.sol";
import { ParametersRegistry } from "../../src/ParametersRegistry.sol";
import { OssifiableProxy } from "../../src/lib/proxy/OssifiableProxy.sol";

import { IEmergencyProtectedTimelock } from "../interfaces/IEmergencyProtectedTimelock.sol";
import { Votes } from "../votes/Votes.sol";
import { Phase2Upgrade, ModuleUpgrade, MetaRegistryUpgrade } from "../votes/Phase2Upgrade.sol";
import { ForkHelpersCommon } from "./Common.sol";

contract SimulateVote is Script, ForkHelpersCommon {
    // curated-onchain-v1, the only external module allowed by LIP-33.
    uint8 internal constant NOR_MODULE_ID = 1;

    // Dropped by the Phase-2 modules.
    bytes32 internal constant REPORT_SLASHED_WITHDRAWN_VALIDATORS_ROLE =
        keccak256("REPORT_SLASHED_WITHDRAWN_VALIDATORS_ROLE");

    // Aragon CallsScript, the EVM script format of Agent.forward
    bytes4 internal constant CALLS_SCRIPT_SPEC_ID = 0x00000001;
    // CallsScript copies the whole script to memory three times per step, so one script with all the steps costs
    // millions of gas.
    uint256 internal constant STEPS_PER_FORWARD = 25;

    struct Call {
        address target;
        bytes data;
    }

    /// @dev The steps of the pending votes, every one of them made by the Agent.
    Call[] internal _calls;
    address internal _dgTimelock;
    address internal _agent;

    error WrongModuleType();
    error MetaRegistryUpgradeMissing();
    error UnexpectedAdmin(address actual, address expected);

    /// @dev Simulation helper only.
    ///      In a real governance vote, all steps below are expected to be executed atomically
    ///      in a single transaction via a temporary vote executor contract.
    function addModule() external {
        _setUp();
        if (moduleType != ModuleType.Community && moduleType != ModuleType.Community0x02) {
            revert WrongModuleType();
        }

        Env memory env = envVars();
        address cbPauser;
        if (moduleType == ModuleType.Community) {
            cbPauser = parseDeployParams(env.DEPLOY_CONFIG).circuitBreakerPauser;
        } else {
            cbPauser = parseDeployParams0x02(env.DEPLOY_CONFIG).circuitBreakerPauser;
        }

        IStakingRouter stakingRouter = IStakingRouter(locator.stakingRouter());
        IBurner burner = IBurner(locator.burner());

        address agent = stakingRouter.getRoleMember(stakingRouter.STAKING_MODULE_MANAGE_ROLE(), 0);
        vm.label(agent, "agent");

        address moduleAdmin = _prepareAdmin(address(module));
        address burnerAdmin = _prepareAdmin(address(burner));

        vm.startBroadcast(burnerAdmin);
        burner.grantRole(burner.DEFAULT_ADMIN_ROLE(), agent);
        vm.stopBroadcast();

        vm.startBroadcast(agent);

        // 1. Add CommunityStaking module
        stakingRouter.addStakingModule({
            _name: "community-staking-v1",
            _stakingModuleAddress: address(module),
            _stakingModuleConfig: IStakingRouter.StakingModuleConfig({
                stakeShareLimit: 2000, // 20%
                priorityExitShareThreshold: 2500, // 25%
                stakingModuleFee: 800, // 8%
                treasuryFee: 200, // 2%
                maxDepositsPerBlock: 30,
                minDepositBlockDistance: 25,
                withdrawalCredentialsType: moduleType == ModuleType.Community ? 0x01 : 0x02
            })
        });
        // 2. burner role
        burner.grantRole(burner.REQUEST_BURN_MY_STETH_ROLE(), address(accounting));
        // TODO: set the ejector's TWG consumer limits once the LIP-38 gateway is live
        // 3. Grant resume to agent
        module.grantRole(module.RESUME_ROLE(), agent);
        // 4. Resume CSM
        module.resume();
        // 5. Revoke resume
        module.revokeRole(module.RESUME_ROLE(), agent);
        // 6. Update initial epoch
        hashConsensus.updateInitialEpoch(47480);
        // 7-13. Register pausers in CircuitBreaker
        circuitBreaker.registerPauser(address(module), cbPauser);
        circuitBreaker.registerPauser(address(accounting), cbPauser);
        circuitBreaker.registerPauser(address(oracle), cbPauser);
        circuitBreaker.registerPauser(address(verifier), cbPauser);
        circuitBreaker.registerPauser(address(ejector), cbPauser);
        if (moduleType == ModuleType.Community) {
            // VettedGate pauser (Community0x02 has no VettedGate)
            circuitBreaker.registerPauser(address(vettedGate), cbPauser);
            circuitBreaker.registerPauser(address(identifiedDVTClusterGate), cbPauser);
        }

        if (moduleType == ModuleType.Community0x02) {
            (, uint256 topUpQueueLimit, , ) = module.getTopUpQueue();
            // Hoodi and local-devnet deployments already use this limit.
            if (topUpQueueLimit != 32) {
                module.grantRole(module.MANAGE_TOP_UP_QUEUE_ROLE(), agent);
                module.setTopUpQueueLimit(32);
                module.revokeRole(module.MANAGE_TOP_UP_QUEUE_ROLE(), agent);
            }
        }

        vm.stopBroadcast();
    }

    /// @dev Simulation helper only.
    ///      In a real governance vote, all steps below are expected to be executed atomically
    ///      in a single transaction via a temporary vote executor contract.
    function addCuratedModule() external {
        initializeFromDeployment();
        if (moduleType != ModuleType.Curated) revert WrongModuleType();

        Env memory env = envVars();
        address cbPauser = parseCuratedDeployParams(env.DEPLOY_CONFIG).circuitBreakerPauser;

        IStakingRouter stakingRouter = IStakingRouter(locator.stakingRouter());
        IBurner burner = IBurner(locator.burner());

        address agent = stakingRouter.getRoleMember(stakingRouter.STAKING_MODULE_MANAGE_ROLE(), 0);
        vm.label(agent, "agent");

        address curatedAdmin = _prepareAdmin(address(curatedModule));
        address burnerAdmin = _prepareAdmin(address(burner));

        vm.startBroadcast(burnerAdmin);
        burner.grantRole(burner.DEFAULT_ADMIN_ROLE(), agent);
        vm.stopBroadcast();

        vm.startBroadcast(agent);

        // 1. Add Curated module
        stakingRouter.addStakingModule({
            _name: "curated-onchain-v2",
            _stakingModuleAddress: address(curatedModule),
            _stakingModuleConfig: IStakingRouter.StakingModuleConfig({
                stakeShareLimit: 2000, // 20%
                priorityExitShareThreshold: 2500, // 25%
                stakingModuleFee: 400, // 4%
                treasuryFee: 600, // 6%
                maxDepositsPerBlock: 30,
                minDepositBlockDistance: 25,
                withdrawalCredentialsType: 0x02
            })
        });

        // 2. burner role
        burner.grantRole(burner.REQUEST_BURN_MY_STETH_ROLE(), address(accounting));
        // TODO: set the ejector's TWG consumer limits once the LIP-38 gateway is live

        // 3. Grant resume to agent
        curatedModule.grantRole(curatedModule.RESUME_ROLE(), agent);
        // 4. Resume Curated module
        curatedModule.resume();
        // 5. Revoke resume
        curatedModule.revokeRole(curatedModule.RESUME_ROLE(), agent);
        // 6. Update initial epoch
        hashConsensus.updateInitialEpoch(47480);
        // 7-11. Register pausers in CircuitBreaker
        circuitBreaker.registerPauser(address(curatedModule), cbPauser);
        circuitBreaker.registerPauser(address(accounting), cbPauser);
        circuitBreaker.registerPauser(address(oracle), cbPauser);
        circuitBreaker.registerPauser(address(verifier), cbPauser);
        circuitBreaker.registerPauser(address(ejector), cbPauser);
        // 13. Allow NOR as the MetaRegistry external module
        metaRegistry.setExternalModuleAllowed(NOR_MODULE_ID, true);

        vm.stopBroadcast();
    }

    /// @dev Simulates the pending votes of the chain found in `VOTES_DIR`, in the order they are to be executed.
    function run() external {
        address agent = _phase2Upgrade();
        if (agent == address(0)) return;

        vm.startBroadcast(agent);
        for (uint256 i; i < _calls.length; ++i) {
            (bool success, bytes memory result) = _calls[i].target.call(_calls[i].data);
            if (!success) {
                // Bubble up the revert data of the failed step.
                assembly ("memory-safe") {
                    revert(add(result, 32), mload(result))
                }
            }
        }
        vm.stopBroadcast();
    }

    /// @dev Writes the pending votes as one Dual Governance proposal to `PROPOSAL_FILE`: the calldata of
    ///      `EmergencyProtectedTimelock.submit` with calls of `Agent.forward`, the timelock, its governance and delays.
    ///      `just vote-pending-dg` executes it as real transactions.
    function writeDualGovernanceProposal() external {
        address agent = _phase2Upgrade();
        if (agent == address(0)) return;

        uint256 count = Math.ceilDiv(_calls.length, STEPS_PER_FORWARD);
        IEmergencyProtectedTimelock.ExternalCall[] memory calls = new IEmergencyProtectedTimelock.ExternalCall[](count);
        for (uint256 i; i < count; ++i) {
            // Aragon CallsScript: the spec id, then the target, the calldata length and the calldata of every call.
            bytes memory evmScript = abi.encodePacked(CALLS_SCRIPT_SPEC_ID);
            uint256 end = Math.min((i + 1) * STEPS_PER_FORWARD, _calls.length);
            for (uint256 j = i * STEPS_PER_FORWARD; j < end; ++j) {
                bytes memory data = _calls[j].data;
                evmScript = abi.encodePacked(evmScript, _calls[j].target, uint32(data.length), data);
            }
            calls[i] = IEmergencyProtectedTimelock.ExternalCall({
                target: agent,
                value: 0,
                payload: abi.encodeWithSignature("forward(bytes)", evmScript)
            });
        }

        IEmergencyProtectedTimelock timelock = IEmergencyProtectedTimelock(_dgTimelock);
        bytes memory submit = abi.encodeCall(timelock.submit, (timelock.getAdminExecutor(), calls));

        string memory out = "proposal";
        vm.serializeAddress(out, "timelock", address(timelock));
        vm.serializeAddress(out, "governance", timelock.getGovernance());
        vm.serializeUint(out, "afterSubmitDelay", timelock.getAfterSubmitDelay());
        vm.serializeUint(out, "afterScheduleDelay", timelock.getAfterScheduleDelay());
        vm.serializeUint(out, "stepsCount", _calls.length);
        vm.writeJson(vm.serializeBytes(out, "submitCalldata", submit), vm.envString("PROPOSAL_FILE"));
    }

    /// @dev Collects the steps of the vote into `_calls`, every one of them made by the Agent. Returns the Agent, or
    ///      zero when the vote is not pending.
    ///      In a real governance vote, all steps are executed atomically in a single transaction by the Dual
    ///      Governance proposal.
    function _phase2Upgrade() internal returns (address agent) {
        (bool pending, string memory json) = _pendingVote(Phase2Upgrade.NAME);
        if (!pending) return address(0);
        _dgTimelock = vm.parseJsonAddress(json, ".dgTimelock");

        // The core upgrade is executed before these steps. It also sets the gateway limits of the new Ejectors.
        _upgradeModule(json, "csm");
        _upgradeModule(json, "csm0x02");
        _upgradeModule(json, "curated");
        return _agent;
    }

    function _upgradeModule(string memory json, string memory moduleKey) internal {
        (bool found, ModuleUpgrade memory u) = Phase2Upgrade.readModule(json, moduleKey);
        if (!found) {
            console.log("No Phase-2 upgrade for", moduleKey);
            return;
        }

        bool curated = keccak256(bytes(moduleKey)) == keccak256("curated");
        MetaRegistryUpgrade memory m;
        if (curated) {
            (found, m) = Phase2Upgrade.readMetaRegistry(json);
            if (!found) revert MetaRegistryUpgradeMissing();
        }

        address agent = _prepareAdmin(u.module);
        address proxyAdmin = OssifiableProxy(payable(u.module)).proxy__getAdmin();
        if (proxyAdmin != agent) revert UnexpectedAdmin(proxyAdmin, agent);
        if (_agent != address(0) && _agent != agent) revert UnexpectedAdmin(agent, _agent);
        _agent = agent;
        vm.label(agent, "agent");

        // 1. Upgrade ParametersRegistry and finalize v4 in a single call
        _call(
            u.parametersRegistry,
            abi.encodeCall(
                OssifiableProxy.proxy__upgradeToAndCall,
                (
                    u.parametersRegistryImpl,
                    abi.encodeCall(ParametersRegistry.finalizeUpgradeV4, (u.slashingPenalty, u.livenessThreshold))
                )
            )
        );
        // 2. Upgrade Accounting
        _call(u.accounting, abi.encodeCall(OssifiableProxy.proxy__upgradeTo, (u.accountingImpl)));
        // 3-5. Set the consensus version of FeeOracle, holding the role for this step only
        FeeOracle oracle = FeeOracle(u.feeOracle);
        bytes32 versionRole = oracle.MANAGE_CONSENSUS_VERSION_ROLE();
        _call(u.feeOracle, abi.encodeCall(oracle.grantRole, (versionRole, agent)));
        _call(u.feeOracle, abi.encodeCall(oracle.setConsensusVersion, (u.consensusVersion)));
        _call(u.feeOracle, abi.encodeCall(oracle.revokeRole, (versionRole, agent)));
        // 6. Upgrade ExitPenalties
        _call(u.exitPenalties, abi.encodeCall(OssifiableProxy.proxy__upgradeTo, (u.exitPenaltiesImpl)));
        // 7. Upgrade MetaRegistry (Curated only)
        if (curated) _call(m.metaRegistry, abi.encodeCall(OssifiableProxy.proxy__upgradeTo, (m.metaRegistryImpl)));
        // 8. Upgrade the module and run its finalizer in a single call
        bytes memory finalizer = curated
            ? abi.encodeCall(ICuratedModule.finalizeUpgradeV3, ())
            : abi.encodeCall(ICSModule.finalizeUpgradeV4, ());
        _call(u.module, abi.encodeCall(OssifiableProxy.proxy__upgradeToAndCall, (u.moduleImpl, finalizer)));

        BaseModule moduleImpl = BaseModule(u.moduleImpl);
        BaseVerifier oldVerifier = BaseVerifier(u.oldVerifier);
        Ejector oldEjector = Ejector(payable(u.oldEjector));

        // 9-10. Revoke the module roles of the previous Verifier
        _call(u.module, abi.encodeCall(moduleImpl.revokeRole, (moduleImpl.VERIFIER_ROLE(), u.oldVerifier)));
        _call(
            u.module,
            abi.encodeCall(
                moduleImpl.revokeRole,
                (moduleImpl.REPORT_REGULAR_WITHDRAWN_VALIDATORS_ROLE(), u.oldVerifier)
            )
        );
        // 11-12. Grant the module roles to the new Verifier
        _call(u.module, abi.encodeCall(moduleImpl.grantRole, (moduleImpl.VERIFIER_ROLE(), u.newVerifier)));
        _call(
            u.module,
            abi.encodeCall(moduleImpl.grantRole, (moduleImpl.REPORT_REGULAR_WITHDRAWN_VALIDATORS_ROLE(), u.newVerifier))
        );
        // 13. Register the new Verifier in CircuitBreaker with the pauser of the previous one
        _call(u.circuitBreaker, abi.encodeCall(ICircuitBreaker.registerPauser, (u.newVerifier, u.verifierPauser)));
        // 14. Unregister the previous Verifier from CircuitBreaker (a zero pauser removes it)
        _call(u.circuitBreaker, abi.encodeCall(ICircuitBreaker.registerPauser, (u.oldVerifier, address(0))));
        // 15-16. Revoke the roles of ResealManager on the previous Verifier
        _call(u.oldVerifier, abi.encodeCall(oldVerifier.revokeRole, (oldVerifier.PAUSE_ROLE(), u.resealManager)));
        _call(u.oldVerifier, abi.encodeCall(oldVerifier.revokeRole, (oldVerifier.RESUME_ROLE(), u.resealManager)));

        // 17. Point ValidatorStrikes to the new Ejector
        _call(u.strikes, abi.encodeCall(IValidatorStrikes.setEjector, (u.newEjector)));
        // 18. Register the new Ejector in CircuitBreaker with the pauser of the previous one
        _call(u.circuitBreaker, abi.encodeCall(ICircuitBreaker.registerPauser, (u.newEjector, u.ejectorPauser)));
        // 19. Unregister the previous Ejector from CircuitBreaker
        _call(u.circuitBreaker, abi.encodeCall(ICircuitBreaker.registerPauser, (u.oldEjector, address(0))));
        // 20-21. Revoke the roles of ResealManager on the previous Ejector
        _call(u.oldEjector, abi.encodeCall(oldEjector.revokeRole, (oldEjector.PAUSE_ROLE(), u.resealManager)));
        _call(u.oldEjector, abi.encodeCall(oldEjector.revokeRole, (oldEjector.RESUME_ROLE(), u.resealManager)));

        // 22. Revoke the role the new module drops
        if (u.slashedWithdrawnReporter != address(0)) {
            _call(
                u.module,
                abi.encodeCall(
                    moduleImpl.revokeRole,
                    (REPORT_SLASHED_WITHDRAWN_VALIDATORS_ROLE, u.slashedWithdrawnReporter)
                )
            );
        }

        if (!curated) return;

        // 23. Add NodeOperatorStrikes to MetaRegistry as a weight boost provider
        _call(
            m.metaRegistry,
            abi.encodeCall(
                IMetaRegistry.addWeightBoostProvider,
                (m.nodeOperatorStrikes, IMetaRegistry.WeightBoostProviderMode.PerNodeOperator)
            )
        );
    }

    function _call(address target, bytes memory data) internal {
        _calls.push(Call({ target: target, data: data }));
    }

    /// @dev A vote is pending while its file exists and its Dual Governance proposal is not executed.
    function _pendingVote(string memory name) internal view returns (bool pending, string memory json) {
        string memory file = Votes.path(name);
        if (!vm.isFile(file)) {
            console.log("No pending vote at", file);
            return (false, json);
        }

        json = vm.readFile(file);
        if (Votes.isExecuted(json)) {
            console.log("The vote is executed, remove it with its steps and tests:", file);
            return (false, json);
        }

        console.log("Simulating the vote at", file);
        return (true, json);
    }
}
