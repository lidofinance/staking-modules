// SPDX-FileCopyrightText: 2026 Lido <info@lido.fi>
// SPDX-License-Identifier: GPL-3.0

pragma solidity 0.8.33;

import { Vm } from "forge-std/Vm.sol";

import { JsonBindings } from "../utils/JsonBindings.sol";

/// @dev The upgrade of one module: its proxies with their new implementations, the Verifier and the Ejector it
///      replaces, and the values the vote sets.
struct ModuleUpgrade {
    address module;
    address moduleImpl;
    address parametersRegistry;
    address parametersRegistryImpl;
    address accounting;
    address accountingImpl;
    address feeOracle;
    address exitPenalties;
    address exitPenaltiesImpl;
    address strikes;
    address circuitBreaker;
    address resealManager;
    address oldVerifier;
    address newVerifier;
    address verifierPauser;
    address oldEjector;
    address newEjector;
    address ejectorPauser;
    // Holder of REPORT_SLASHED_WITHDRAWN_VALIDATORS_ROLE, a role the new module drops.
    address slashedWithdrawnReporter;
    uint256 slashingPenalty;
    uint256 livenessThreshold;
    uint256 consensusVersion;
}

/// @dev The MetaRegistry upgrade of the Curated module and the weight boost provider it adds.
struct MetaRegistryUpgrade {
    address metaRegistry;
    address metaRegistryImpl;
    address nodeOperatorStrikes;
}

/// @dev The vote upgrading the modules to Phase-2, a `ModuleUpgrade` per module under `.<module>.upgrade` and the
///      `MetaRegistryUpgrade` under `.curated.metaRegistry`.
library Phase2Upgrade {
    Vm private constant vm = Vm(address(uint160(uint256(keccak256("hevm cheat code")))));

    string internal constant NAME = "phase-2-upgrade";

    function readModule(
        string memory json,
        string memory moduleKey
    ) internal view returns (bool found, ModuleUpgrade memory upgrade) {
        string memory key = _moduleKey(moduleKey);
        if (!vm.keyExistsJson(json, key)) return (false, upgrade);
        return (true, JsonBindings.deserializeModuleUpgrade(json, key));
    }

    function readMetaRegistry(
        string memory json
    ) internal view returns (bool found, MetaRegistryUpgrade memory upgrade) {
        string memory key = ".curated.metaRegistry";
        if (!vm.keyExistsJson(json, key)) return (false, upgrade);
        return (true, JsonBindings.deserializeMetaRegistryUpgrade(json, key));
    }

    /// @dev Field by field, since `serializeJsonType` orders the keys at random in scripts.
    function writeModule(string memory file, string memory moduleKey, ModuleUpgrade memory u) internal {
        string memory key = _moduleKey(moduleKey);
        _write(file, key, ".module", u.module);
        _write(file, key, ".moduleImpl", u.moduleImpl);
        _write(file, key, ".parametersRegistry", u.parametersRegistry);
        _write(file, key, ".parametersRegistryImpl", u.parametersRegistryImpl);
        _write(file, key, ".accounting", u.accounting);
        _write(file, key, ".accountingImpl", u.accountingImpl);
        _write(file, key, ".feeOracle", u.feeOracle);
        _write(file, key, ".exitPenalties", u.exitPenalties);
        _write(file, key, ".exitPenaltiesImpl", u.exitPenaltiesImpl);
        _write(file, key, ".strikes", u.strikes);
        _write(file, key, ".circuitBreaker", u.circuitBreaker);
        _write(file, key, ".resealManager", u.resealManager);
        _write(file, key, ".oldVerifier", u.oldVerifier);
        _write(file, key, ".newVerifier", u.newVerifier);
        _write(file, key, ".verifierPauser", u.verifierPauser);
        _write(file, key, ".oldEjector", u.oldEjector);
        _write(file, key, ".newEjector", u.newEjector);
        _write(file, key, ".ejectorPauser", u.ejectorPauser);
        _write(file, key, ".slashedWithdrawnReporter", u.slashedWithdrawnReporter);
        vm.writeJson(vm.toString(u.slashingPenalty), file, string.concat(key, ".slashingPenalty"));
        vm.writeJson(vm.toString(u.livenessThreshold), file, string.concat(key, ".livenessThreshold"));
        vm.writeJson(vm.toString(u.consensusVersion), file, string.concat(key, ".consensusVersion"));
    }

    function writeMetaRegistry(string memory file, MetaRegistryUpgrade memory u) internal {
        string memory key = ".curated.metaRegistry";
        _write(file, key, ".metaRegistry", u.metaRegistry);
        _write(file, key, ".metaRegistryImpl", u.metaRegistryImpl);
        _write(file, key, ".nodeOperatorStrikes", u.nodeOperatorStrikes);
    }

    function _write(string memory file, string memory key, string memory field, address value) private {
        vm.writeJson(vm.toString(value), file, string.concat(key, field));
    }

    function _moduleKey(string memory moduleKey) private pure returns (string memory) {
        return string.concat(".", moduleKey, ".upgrade");
    }
}
