// SPDX-FileCopyrightText: 2026 Lido <info@lido.fi>
// SPDX-License-Identifier: GPL-3.0

pragma solidity 0.8.33;

import { WCType } from "./WithdrawalCredentials.sol";

/// @dev Deployment parameters shared by CSM, CSM 0x02 and Curated, including their legacy artifacts.
struct CommonDeployParams {
    address lidoLocatorAddress;
    address aragonAgent;
    address proxyAdmin;
    address easyTrackEVMScriptExecutor;
    address generalDelayedPenaltyReporter;
    address resealManager;
    address secondAdminAddress;
    address chargePenaltyRecipient;
    bytes32 moduleType;
    uint256 queueLowestPriority;
    uint256 bondLockPeriod;
    uint256 minBondLockPeriod;
    uint256 maxBondLockPeriod;
    uint256 secondsPerSlot;
    uint256 slotsPerEpoch;
    uint256 clGenesisTime;
    uint256 oracleReportEpochsPerFrame;
    uint256 fastLaneLengthSlots;
    uint256 consensusVersion;
    address[] oracleMembers;
    uint256 hashConsensusQuorum;
    uint256 verifierFirstSupportedSlot;
    uint256 verifierGloasSlot;
    WCType verifierWcType;
    uint256 capellaSlot;
    uint256 minWithdrawalRatio;
    uint256[2][] defaultBondCurve;
    uint256 defaultKeyRemovalCharge;
    uint256 defaultGeneralDelayedPenaltyAdditionalFine;
    uint256 defaultKeysLimit;
    uint256 defaultAvgPerfLeewayBP;
    uint256 defaultRewardShareBP;
    uint256 defaultStrikesLifetimeFrames;
    uint256 defaultStrikesThreshold;
    uint256 defaultQueuePriority;
    uint256 defaultQueueMaxDeposits;
    uint256 defaultBadPerformancePenalty;
    uint256 defaultAttestationsWeight;
    uint256 defaultBlocksWeight;
    uint256 defaultSyncWeight;
    uint256 defaultAllowedExitDelay;
    uint256 defaultExitDelayFee;
    uint256 defaultMaxElWithdrawalRequestFee;
    address penaltiesManager;
}
