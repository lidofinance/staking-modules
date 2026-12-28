// SPDX-FileCopyrightText: 2026 Lido <info@lido.fi>
// SPDX-License-Identifier: GPL-3.0

pragma solidity 0.8.33;

import { DeployCSM0x02Phase2UpgradeBase } from "./DeployCSM0x02Phase2UpgradeBase.s.sol";
import { DeployCSM0x02Hoodi } from "./DeployCSM0x02Hoodi.s.sol";

contract DeployCSM0x02Phase2UpgradeHoodi is DeployCSM0x02Phase2UpgradeBase, DeployCSM0x02Hoodi {}
