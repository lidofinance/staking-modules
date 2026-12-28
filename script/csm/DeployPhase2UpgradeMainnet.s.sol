// SPDX-FileCopyrightText: 2026 Lido <info@lido.fi>
// SPDX-License-Identifier: GPL-3.0

pragma solidity 0.8.33;

import { DeployPhase2UpgradeBase } from "./DeployPhase2UpgradeBase.s.sol";
import { DeployMainnet } from "./DeployMainnet.s.sol";

contract DeployPhase2UpgradeMainnet is DeployPhase2UpgradeBase, DeployMainnet {}
