// SPDX-FileCopyrightText: 2026 Lido <info@lido.fi>
// SPDX-License-Identifier: GPL-3.0

pragma solidity 0.8.33;

interface IEmergencyProtectedTimelock {
    enum ProposalStatus {
        NotExist,
        Submitted,
        Scheduled,
        Executed,
        Cancelled
    }

    struct ProposalDetails {
        uint256 id;
        address executor;
        uint40 submittedAt;
        uint40 scheduledAt;
        ProposalStatus status;
    }

    struct ExternalCall {
        address target;
        uint96 value;
        bytes payload;
    }

    function submit(address executor, ExternalCall[] calldata calls) external returns (uint256 newProposalId);

    function schedule(uint256 proposalId) external;

    function execute(uint256 proposalId) external;

    /// @dev Reverts for a proposal that does not exist.
    function getProposalDetails(uint256 proposalId) external view returns (ProposalDetails memory);

    function getProposalsCount() external view returns (uint256 count);

    function getAdminExecutor() external view returns (address);

    function getGovernance() external view returns (address);

    /// @dev A `Duration`, seconds as uint32.
    function getAfterSubmitDelay() external view returns (uint32);

    function getAfterScheduleDelay() external view returns (uint32);
}
