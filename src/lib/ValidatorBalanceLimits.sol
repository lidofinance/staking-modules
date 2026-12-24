// SPDX-FileCopyrightText: 2026 Lido <info@lido.fi>
// SPDX-License-Identifier: GPL-3.0

pragma solidity 0.8.33;

library ValidatorBalanceLimits {
    uint256 internal constant MIN_ACTIVATION_BALANCE = 32 ether;
    uint256 internal constant MAX_EFFECTIVE_BALANCE = 2048 ether;
    uint256 internal constant MAX_EXTRA_BALANCE = MAX_EFFECTIVE_BALANCE - MIN_ACTIVATION_BALANCE;

    // The deposit contract accepts whole gwei only.
    uint256 internal constant TOP_UP_STEP = 1 gwei;
    // StakingRouter expects non-zero top-up allocations to be at least 1 ether.
    uint256 internal constant MIN_TOP_UP = 1 ether;

    function normalizeExtraBalance(uint256 balanceWei) internal pure returns (uint256) {
        if (balanceWei <= MIN_ACTIVATION_BALANCE) return 0;

        uint256 extraBalance = balanceWei - MIN_ACTIVATION_BALANCE;
        return extraBalance > MAX_EXTRA_BALANCE ? MAX_EXTRA_BALANCE : extraBalance;
    }

    /// @dev Rounds a value down to an amount a key can be topped up with, zero if it is below MIN_TOP_UP.
    function quantizeTopUp(uint256 value) internal pure returns (uint256) {
        if (value < MIN_TOP_UP) return 0;
        unchecked {
            return value - (value % TOP_UP_STEP);
        }
    }
}
