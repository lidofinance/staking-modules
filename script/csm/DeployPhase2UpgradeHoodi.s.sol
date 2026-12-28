// SPDX-FileCopyrightText: 2026 Lido <info@lido.fi>
// SPDX-License-Identifier: GPL-3.0

pragma solidity 0.8.33;

import { DeployPhase2UpgradeBase } from "./DeployPhase2UpgradeBase.s.sol";
import { DeployHoodi } from "./DeployHoodi.s.sol";

contract DeployPhase2UpgradeHoodi is DeployPhase2UpgradeBase, DeployHoodi {}
