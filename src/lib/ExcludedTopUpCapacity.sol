// SPDX-FileCopyrightText: 2026 Lido <info@lido.fi>
// SPDX-License-Identifier: GPL-3.0

pragma solidity 0.8.33;

/// @dev Top-up capacity of the Node Operators skipped by the top-up allocation.
///      A non-zero value means the Node Operator is skipped. The total is subtracted from the module capacity.
library ExcludedTopUpCapacity {
    struct Storage {
        mapping(uint256 nodeOperatorId => uint256) byOperator;
        uint256 total;
    }

    bytes32 private constant EXCLUDED_TOP_UP_CAPACITY_POSITION = keccak256("lido.CuratedModule.excludedTopUpCapacity");

    function set(uint256 nodeOperatorId, uint256 capacity) internal {
        Storage storage $ = _storage();
        uint256 stored = $.byOperator[nodeOperatorId];
        if (capacity == stored) return;

        $.byOperator[nodeOperatorId] = capacity;
        $.total = $.total - stored + capacity;
    }

    function get(uint256 nodeOperatorId) internal view returns (uint256) {
        return _storage().byOperator[nodeOperatorId];
    }

    function total() internal view returns (uint256) {
        return _storage().total;
    }

    function _storage() private pure returns (Storage storage $) {
        bytes32 position = EXCLUDED_TOP_UP_CAPACITY_POSITION;
        assembly ("memory-safe") {
            // Anchor the struct at the fixed position: the mapping takes this slot, the total the next one.
            $.slot := position
        }
    }
}
