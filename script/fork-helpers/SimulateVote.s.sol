// SPDX-FileCopyrightText: 2026 Lido <info@lido.fi>
// SPDX-License-Identifier: GPL-3.0

pragma solidity 0.8.33;

import { Script } from "forge-std/Script.sol";
import { console } from "forge-std/console.sol";

import { IStakingRouter } from "../../src/interfaces/IStakingRouter.sol";
import { IBurner } from "../../src/interfaces/IBurner.sol";

import { Votes } from "../votes/Votes.sol";
import { ForkHelpersCommon } from "./Common.sol";

contract SimulateVote is Script, ForkHelpersCommon {
    // curated-onchain-v1, the only external module allowed by LIP-33.
    uint8 internal constant NOR_MODULE_ID = 1;

    error WrongModuleType();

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
    function run() external {}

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
