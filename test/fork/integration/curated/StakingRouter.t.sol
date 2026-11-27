// SPDX-FileCopyrightText: 2026 Lido <info@lido.fi>
// SPDX-License-Identifier: GPL-3.0

pragma solidity 0.8.33;

import { IStakingModuleV2 } from "src/interfaces/IStakingModule.sol";
import { ICuratedModule } from "src/interfaces/ICuratedModule.sol";
import { IMetaRegistry } from "src/interfaces/IMetaRegistry.sol";
import { SigningKeys } from "src/lib/SigningKeys.sol";
import { ValidatorBalanceLimits } from "src/lib/ValidatorBalanceLimits.sol";
import { CuratedDepositAllocator } from "src/lib/allocator/CuratedDepositAllocator.sol";
import { CuratedVerifier } from "src/CuratedVerifier.sol";
import { MetaRegistry } from "src/MetaRegistry.sol";

import { CuratedVerifierProofs } from "../../../helpers/CuratedVerifierProofs.sol";
import { CuratedIntegrationBase } from "../common/ModuleTypeBase.sol";
import { StakingRouterIntegrationTestBase } from "../common/StakingRouter.t.sol";

contract StakingRouterIntegrationTestCurated is StakingRouterIntegrationTestBase, CuratedIntegrationBase {
    /// @dev Mirrors the internal `CuratedModule.INITIALIZED_VERSION`.
    uint64 internal constant CURATED_V2_VERSION = 2;

    address internal topUpGateway;

    modifier whenUpgradedToV2() {
        if (module.getInitializedVersion() < CURATED_V2_VERSION) {
            vm.skip(true, "Curated v2 upgrade is not executed");
        }
        _;
    }

    function setUp() public override {
        super.setUp();

        topUpGateway = locator.topUpGateway();

        address metaRegistryAdmin = metaRegistry.getRoleMember(metaRegistry.DEFAULT_ADMIN_ROLE(), 0);
        bytes32 manageOperatorGroupsRole = metaRegistry.MANAGE_OPERATOR_GROUPS_ROLE();
        vm.prank(metaRegistryAdmin);
        metaRegistry.grantRole(manageOperatorGroupsRole, address(this));

        _maximizeModuleShare(moduleId);
        _disableDepositsForOtherModules(moduleId);
        hugeDeposit();
    }

    function test_routerDeposit_happyPath_callsObtainDepositDataAndUsesReturnedCount() public assertInvariants {
        integrationHelpers.getDepositableNodeOperator(nextAddress());

        (, uint256 depositedBefore, ) = module.getStakingModuleSummary();

        uint256 requestedDeposits = _getExpectedRouterDepositRequestCount();
        assertGt(requestedDeposits, 0);
        vm.expectCall(
            address(module),
            abi.encodeWithSelector(module.obtainDepositData.selector, requestedDeposits, "")
        );
        vm.prank(locator.depositSecurityModule());
        stakingRouter.deposit(moduleId, "");

        (, uint256 depositedAfter, ) = module.getStakingModuleSummary();
        uint256 actualDeposits = depositedAfter - depositedBefore;
        assertGt(actualDeposits, 0);
        assertLe(actualDeposits, requestedDeposits);
    }

    function test_routerDeposit_curatedCanReturnLessThanRequested() public assertInvariants {
        _clearAllOperatorGroups(metaRegistry);

        address overweightOperatorOwner = nextAddress();
        uint256 overweightOperatorId = integrationHelpers.addNodeOperator(overweightOperatorOwner, 10);

        vm.startPrank(address(stakingRouter));
        module.obtainDepositData(10, "");
        vm.stopPrank();

        _addValidatorKeys(overweightOperatorOwner, overweightOperatorId, 10, 10);

        integrationHelpers.addNodeOperator(nextAddress(), 1);

        (, uint256 depositedBefore, ) = module.getStakingModuleSummary();

        uint256 requestedDeposits = _getExpectedRouterDepositRequestCount();
        assertGt(requestedDeposits, 1);
        vm.expectCall(
            address(module),
            abi.encodeWithSelector(module.obtainDepositData.selector, requestedDeposits, "")
        );
        vm.prank(locator.depositSecurityModule());
        stakingRouter.deposit(moduleId, "");

        (, uint256 depositedAfter, ) = module.getStakingModuleSummary();
        uint256 actualDeposits = depositedAfter - depositedBefore;
        assertEq(actualDeposits, 2);
        assertLt(actualDeposits, requestedDeposits);
    }

    function test_routerTopUp_callsAllocateDeposits() public whenUpgradedToV2 assertInvariants {
        (uint256 noId, uint256 keyIndex, bytes memory pubkey) = integrationHelpers.getDepositableTopUpNodeOperator(
            nextAddress()
        );

        (
            uint256[] memory keyIndices,
            uint256[] memory operatorIds,
            bytes[] memory pubkeys,
            uint256[] memory topUpLimits
        ) = _singleTopUpArrays(noId, keyIndex, pubkey, 1 ether);

        uint256 expectedMaxDepositAmount = _getExpectedRouterTopUpAmount();
        uint256 keyAllocatedBalanceBefore = module.getKeyAllocatedBalances(noId, keyIndex, 1)[0];
        ICuratedModule curatedModule = ICuratedModule(address(module));
        uint256 operatorBalanceBefore = curatedModule.getNodeOperatorBalance(noId);

        vm.expectCall(
            address(module),
            abi.encodeWithSelector(
                IStakingModuleV2.allocateDeposits.selector,
                expectedMaxDepositAmount,
                pubkeys,
                keyIndices,
                operatorIds,
                topUpLimits
            )
        );

        vm.prank(topUpGateway);
        stakingRouter.topUp(moduleId, keyIndices, operatorIds, pubkeys, topUpLimits);

        uint256 keyAllocatedBalanceAfter = module.getKeyAllocatedBalances(noId, keyIndex, 1)[0];
        uint256 operatorBalanceAfter = curatedModule.getNodeOperatorBalance(noId);
        uint256 keyDelta = keyAllocatedBalanceAfter - keyAllocatedBalanceBefore;
        uint256 operatorDelta = operatorBalanceAfter - operatorBalanceBefore;

        assertEq(operatorDelta, keyDelta);
        assertLe(keyDelta, topUpLimits[0]);
        assertLe(keyDelta, expectedMaxDepositAmount);
        assertEq(keyDelta % 1 ether, 0);
    }

    function test_routerTopUp_subEtherLimitDoesNotAllocate() public whenUpgradedToV2 assertInvariants {
        (uint256 noId, uint256 keyIndex, bytes memory pubkey) = integrationHelpers.getDepositableTopUpNodeOperator(
            nextAddress()
        );

        (
            uint256[] memory keyIndices,
            uint256[] memory operatorIds,
            bytes[] memory pubkeys,
            uint256[] memory topUpLimits
        ) = _singleTopUpArrays(noId, keyIndex, pubkey, 0.5 ether);

        ICuratedModule curatedModule = ICuratedModule(address(module));
        uint256 keyAllocatedBalanceBefore = module.getKeyAllocatedBalances(noId, keyIndex, 1)[0];
        uint256 operatorBalanceBefore = curatedModule.getNodeOperatorBalance(noId);

        vm.prank(topUpGateway);
        stakingRouter.topUp(moduleId, keyIndices, operatorIds, pubkeys, topUpLimits);

        assertEq(module.getKeyAllocatedBalances(noId, keyIndex, 1)[0], keyAllocatedBalanceBefore);
        assertEq(curatedModule.getNodeOperatorBalance(noId), operatorBalanceBefore);
    }

    function test_routerTopUp_repeatedZeroLimitsDoNotChangeNonce() public whenUpgradedToV2 assertInvariants {
        (uint256 noId, uint256 keyIndex, bytes memory pubkey) = integrationHelpers.getDepositableTopUpNodeOperator(
            nextAddress()
        );

        (
            uint256[] memory keyIndices,
            uint256[] memory operatorIds,
            bytes[] memory pubkeys,
            uint256[] memory topUpLimits
        ) = _singleTopUpArrays(noId, keyIndex, pubkey, 0);

        assertGe(_getExpectedRouterTopUpAmount(), 2 ether);
        uint256 nonce = stakingRouter.getStakingModuleNonce(moduleId);
        uint256 stake = module.getTotalModuleStake();

        for (uint256 i; i < 2; ++i) {
            vm.prank(topUpGateway);
            stakingRouter.topUp(moduleId, keyIndices, operatorIds, pubkeys, topUpLimits);

            assertEq(stakingRouter.getStakingModuleNonce(moduleId), nonce);
            assertEq(module.getTotalModuleStake(), stake);
        }
    }

    function test_routerTopUp_followsTopUpAllocationFlag() public whenUpgradedToV2 assertInvariants {
        (uint256 noId, address owner) = _addDepositedNodeOperator();

        // The first deposit leaves top-up allocation disabled.
        assertEq(_topUpFirstKey(noId, CuratedDepositAllocator.TOP_UP_STEP), 0, "new operator");

        _enableTopUpAllocation(noId);
        assertEq(
            _topUpFirstKey(noId, CuratedDepositAllocator.TOP_UP_STEP),
            CuratedDepositAllocator.TOP_UP_STEP,
            "enabled"
        );

        vm.prank(owner);
        curatedModule.disableTopUpAllocation(noId);
        assertEq(_topUpFirstKey(noId, CuratedDepositAllocator.TOP_UP_STEP), 0, "disabled by owner");

        _enableTopUpAllocation(noId);
        assertEq(
            _topUpFirstKey(noId, CuratedDepositAllocator.TOP_UP_STEP),
            CuratedDepositAllocator.TOP_UP_STEP,
            "enabled again"
        );
    }

    function test_routerTopUp_balanceProofRaisesAllocatedBalance()
        public
        whenUpgradedToV2
        whenGloasVerifier
        assertInvariants
    {
        (uint256 noId, ) = _addDepositedNodeOperator();
        _enableTopUpAllocation(noId);
        uint256 allocated = _topUpFirstKey(noId, CuratedDepositAllocator.TOP_UP_STEP);
        assertEq(allocated, CuratedDepositAllocator.TOP_UP_STEP, "topped up");

        uint256 operatorBalanceBefore = curatedModule.getNodeOperatorBalance(noId);
        // The confirmed balance above the allocated one raises the allocated balance of the key.
        uint256 confirmed = allocated + 6 ether;
        uint256 balance = ValidatorBalanceLimits.MIN_ACTIVATION_BALANCE + confirmed;
        CuratedVerifier curatedVerifier = CuratedVerifier(address(verifier));
        curatedVerifier.processBalanceProof(CuratedVerifierProofs.balanceProof(curatedVerifier, noId, 0, balance));

        assertEq(module.getKeyAllocatedBalances(noId, 0, 1)[0], confirmed, "key allocated balance");
        assertEq(
            curatedModule.getNodeOperatorBalance(noId) - operatorBalanceBefore,
            confirmed - allocated,
            "operator balance"
        );
    }

    function test_routerTopUp_slashedKeyIsNotAllocated() public whenUpgradedToV2 whenGloasVerifier assertInvariants {
        // The second key keeps the module eligible for a router allocation after the first key exits.
        uint256 noId = integrationHelpers.addDepositedNodeOperator(nextAddress(), 2);
        _enableTopUpAllocation(noId);
        assertEq(
            _topUpFirstKey(noId, CuratedDepositAllocator.TOP_UP_STEP),
            CuratedDepositAllocator.TOP_UP_STEP,
            "topped up"
        );

        CuratedVerifier curatedVerifier = CuratedVerifier(address(verifier));
        curatedVerifier.processSlashedProof(CuratedVerifierProofs.slashedProof(curatedVerifier, noId, 0));

        assertEq(_topUpFirstKey(noId, CuratedDepositAllocator.TOP_UP_STEP), 0, "slashed");
    }

    function test_routerTopUp_slashedOperatorIsNotAllocatedUntilSettleDeadline()
        public
        whenUpgradedToV2
        whenGloasVerifier
        assertInvariants
    {
        uint256 noId = integrationHelpers.addDepositedNodeOperator(nextAddress(), 2);
        _enableTopUpAllocation(noId);

        CuratedVerifier curatedVerifier = CuratedVerifier(address(verifier));
        curatedVerifier.processSlashedProof(CuratedVerifierProofs.slashedProof(curatedVerifier, noId, 1));

        assertEq(_topUpFirstKey(noId, CuratedDepositAllocator.TOP_UP_STEP), 0, "settlement period");

        vm.warp(module.getSlashingSettleDeadline(noId));
        assertEq(
            _topUpFirstKey(noId, CuratedDepositAllocator.TOP_UP_STEP),
            CuratedDepositAllocator.TOP_UP_STEP,
            "settled"
        );
    }

    function test_routerTopUp_withdrawnKeyIsNotAllocated() public whenUpgradedToV2 whenGloasVerifier assertInvariants {
        uint256 noId = integrationHelpers.addDepositedNodeOperator(nextAddress(), 2);
        _enableTopUpAllocation(noId);
        assertEq(
            _topUpFirstKey(noId, CuratedDepositAllocator.TOP_UP_STEP),
            CuratedDepositAllocator.TOP_UP_STEP,
            "topped up"
        );

        CuratedVerifier curatedVerifier = CuratedVerifier(address(verifier));
        curatedVerifier.processWithdrawnProof(CuratedVerifierProofs.withdrawnProof(curatedVerifier, noId, 0));

        assertEq(_topUpFirstKey(noId, CuratedDepositAllocator.TOP_UP_STEP), 0, "withdrawn");
    }

    function test_routerTopUp_revertsOnInvalidSigningKey() public whenUpgradedToV2 {
        (uint256 noId, uint256 keyIndex, ) = integrationHelpers.getDepositableTopUpNodeOperator(nextAddress());
        bytes memory invalidPubkey = new bytes(48);
        (
            uint256[] memory keyIndices,
            uint256[] memory operatorIds,
            bytes[] memory pubkeys,
            uint256[] memory topUpLimits
        ) = _singleTopUpArrays(noId, keyIndex, invalidPubkey, 1 ether);

        vm.expectRevert(SigningKeys.InvalidSigningKey.selector);
        vm.prank(topUpGateway);
        stakingRouter.topUp(moduleId, keyIndices, operatorIds, pubkeys, topUpLimits);
    }

    function _singleTopUpArrays(
        uint256 noId,
        uint256 keyIndex,
        bytes memory pubkey,
        uint256 topUpLimit
    )
        internal
        pure
        returns (
            uint256[] memory keyIndices,
            uint256[] memory operatorIds,
            bytes[] memory pubkeys,
            uint256[] memory topUpLimits
        )
    {
        keyIndices = new uint256[](1);
        keyIndices[0] = keyIndex;

        operatorIds = new uint256[](1);
        operatorIds[0] = noId;

        pubkeys = new bytes[](1);
        pubkeys[0] = pubkey;

        topUpLimits = new uint256[](1);
        topUpLimits[0] = topUpLimit;
    }

    /// @dev Tops up the first key of `noId` through the router by up to `topUpLimit` and returns the amount allocated
    ///      to it.
    function _topUpFirstKey(uint256 noId, uint256 topUpLimit) internal returns (uint256 allocated) {
        // The router passes enough to top up the key, so a zero allocation comes from the module.
        assertGe(_getExpectedRouterTopUpAmount(), topUpLimit, "router top-up amount");

        (
            uint256[] memory keyIndices,
            uint256[] memory operatorIds,
            bytes[] memory pubkeys,
            uint256[] memory topUpLimits
        ) = _singleTopUpArrays(noId, 0, module.getSigningKeys(noId, 0, 1), topUpLimit);

        uint256 keyBalanceBefore = module.getKeyAllocatedBalances(noId, 0, 1)[0];
        uint256 operatorBalanceBefore = curatedModule.getNodeOperatorBalance(noId);

        vm.prank(topUpGateway);
        stakingRouter.topUp(moduleId, keyIndices, operatorIds, pubkeys, topUpLimits);

        allocated = module.getKeyAllocatedBalances(noId, 0, 1)[0] - keyBalanceBefore;
        assertEq(curatedModule.getNodeOperatorBalance(noId) - operatorBalanceBefore, allocated, "operator balance");
    }

    /// @dev Adds an operator with one deposited key. Initial deposits leave top-up allocation disabled.
    function _addDepositedNodeOperator() internal returns (uint256 noId, address owner) {
        owner = nextAddress();
        noId = integrationHelpers.addDepositedNodeOperator(owner, 1);
    }

    function _enableTopUpAllocation(uint256 noId) internal {
        address enabler = curatedModule.getRoleMember(curatedModule.ENABLE_TOP_UP_ALLOCATION_ROLE(), 0);
        vm.prank(enabler);
        curatedModule.enableTopUpAllocation(noId);
    }

    function _addValidatorKeys(address owner, uint256 nodeOperatorId, uint256 keysCount, uint256 startIndex) internal {
        (bytes memory keys, bytes memory signatures) = keysSignatures(keysCount, startIndex);
        uint256 amount = accounting.getRequiredBondForNextKeys(nodeOperatorId, keysCount);

        vm.deal(owner, amount);
        vm.prank(owner);
        module.addValidatorKeysETH{ value: amount }(owner, nodeOperatorId, keysCount, keys, signatures);
    }

    function _clearAllOperatorGroups(MetaRegistry registry) internal {
        IMetaRegistry.OperatorGroup memory emptyGroup;
        uint256 groupsCount = registry.getOperatorGroupsCount();
        for (uint256 groupId = 1; groupId <= groupsCount; ++groupId) {
            registry.createOrUpdateOperatorGroup(groupId, emptyGroup);
        }
    }
}
