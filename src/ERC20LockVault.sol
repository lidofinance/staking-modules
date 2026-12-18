// SPDX-FileCopyrightText: 2026 Lido <info@lido.fi>
// SPDX-License-Identifier: GPL-3.0

pragma solidity 0.8.33;

import { Initializable } from "@openzeppelin/contracts/proxy/utils/Initializable.sol";
import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import { SafeERC20 } from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";

import { IBaseModule } from "./interfaces/IBaseModule.sol";
import { IERC20LockVault } from "./interfaces/IERC20LockVault.sol";

/// @notice Base of the per-operator vaults holding locked ERC20 tokens.
abstract contract ERC20LockVault is IERC20LockVault, Initializable {
    using SafeERC20 for IERC20;

    address public immutable TOKEN;
    address public immutable PROVIDER;
    IBaseModule public immutable MODULE;

    uint256 private _nodeOperatorId;

    constructor(address token, address provider, address module) {
        if (token == address(0)) revert ZeroTokenAddress();
        if (provider == address(0)) revert ZeroProviderAddress();
        if (module == address(0)) revert ZeroModuleAddress();

        TOKEN = token;
        PROVIDER = provider;
        MODULE = IBaseModule(module);

        _disableInitializers();
    }

    /// @inheritdoc IERC20LockVault
    function initialize(uint256 nodeOperatorId_) external virtual initializer {
        _nodeOperatorId = nodeOperatorId_;
    }

    /// @inheritdoc IERC20LockVault
    function transferTokens(address receiver, uint256 amount) external {
        _onlyProvider();
        IERC20(TOKEN).safeTransfer(receiver, amount);
    }

    /// @inheritdoc IERC20LockVault
    function nodeOperatorId() external view returns (uint256) {
        return _nodeOperatorId;
    }

    function _onlyVaultOwner() internal view {
        if (msg.sender != MODULE.getNodeOperatorOwner(_nodeOperatorId)) revert SenderIsNotNodeOperatorOwner();
    }

    function _onlyProvider() internal view {
        if (msg.sender != PROVIDER) revert SenderIsNotProvider();
    }
}
