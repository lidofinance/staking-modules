// SPDX-FileCopyrightText: 2026 Lido <info@lido.fi>
// SPDX-License-Identifier: GPL-3.0

pragma solidity 0.8.33;

import { ICuratedModule } from "./ICuratedModule.sol";

/// @notice Weight multiplier provider consumed by MetaRegistry.
/// @dev MetaRegistry accepts only providers that report this interface via ERC-165.
interface IWeightBoostProvider {
    error ZeroModuleAddress();
    error ZeroAdminAddress();
    error NodeOperatorDoesNotExist();
    error SenderIsNotNodeOperatorOwner();

    /// @notice Curated module the provider serves; its MetaRegistry consumes the weight boost.
    function MODULE() external view returns (ICuratedModule);

    /// @notice Returns the initialized version of the contract.
    function getInitializedVersion() external view returns (uint64);

    /// @notice Returns the weight multiplier in basis points for a Node Operator.
    /// @param nodeOperatorId ID of the Node Operator.
    /// @return multiplierBP Full multiplier in basis points. 10_000 means no scaling.
    function getWeightBoostMultiplierBP(uint256 nodeOperatorId) external view returns (uint256 multiplierBP);
}
