// SPDX-FileCopyrightText: 2026 Lido <info@lido.fi>
// SPDX-License-Identifier: GPL-3.0

pragma solidity 0.8.33;

import { ERC20LockVault } from "./ERC20LockVault.sol";
import { IAragonVotingLockVault } from "./interfaces/IAragonVotingLockVault.sol";
import { ILidoAragonVoting } from "./interfaces/ILidoAragonVoting.sol";
import { ISnapshotDelegation } from "./interfaces/ISnapshotDelegation.sol";
import { ISnapshotDelegationLockVault } from "./interfaces/ISnapshotDelegationLockVault.sol";

/// @notice ERC20 lock vault with Lido Aragon Voting and Snapshot delegation capabilities.
contract LidoGovernanceLockVault is ERC20LockVault, IAragonVotingLockVault, ISnapshotDelegationLockVault {
    address public immutable VOTING_CONTRACT;
    address public immutable SNAPSHOT_DELEGATION;

    bytes32 private constant SNAPSHOT_ALL_SPACES = bytes32(0);

    constructor(
        address token,
        address provider,
        address module,
        address votingContract,
        address snapshotDelegation
    ) ERC20LockVault(token, provider, module) {
        if (votingContract == address(0)) revert ZeroVotingContractAddress();
        if (snapshotDelegation == address(0)) revert ZeroSnapshotDelegationAddress();

        VOTING_CONTRACT = votingContract;
        SNAPSHOT_DELEGATION = snapshotDelegation;
    }

    /// @inheritdoc IAragonVotingLockVault
    function assignVotingDelegate(address votingDelegate) external {
        _onlyVaultOwner();

        ILidoAragonVoting(VOTING_CONTRACT).assignDelegate(votingDelegate);
    }

    /// @inheritdoc IAragonVotingLockVault
    function unassignVotingDelegate() external {
        _onlyVaultOwner();

        ILidoAragonVoting(VOTING_CONTRACT).unassignDelegate();
    }

    /// @inheritdoc ISnapshotDelegationLockVault
    function assignSnapshotDelegate(address snapshotDelegate) external {
        _onlyVaultOwner();

        ISnapshotDelegation(SNAPSHOT_DELEGATION).setDelegate(SNAPSHOT_ALL_SPACES, snapshotDelegate);
    }

    /// @inheritdoc ISnapshotDelegationLockVault
    function unassignSnapshotDelegate() external {
        _onlyVaultOwner();

        ISnapshotDelegation(SNAPSHOT_DELEGATION).clearDelegate(SNAPSHOT_ALL_SPACES);
    }

    /// @inheritdoc IAragonVotingLockVault
    function vote(uint256 voteId, bool support) external {
        _onlyVaultOwner();

        ILidoAragonVoting(VOTING_CONTRACT).vote(voteId, support, false);
    }
}
