// SPDX-FileCopyrightText: 2026 Lido <info@lido.fi>
// SPDX-License-Identifier: GPL-3.0

pragma solidity 0.8.33;

import { Test } from "forge-std/Test.sol";

import { ParametersRegistry } from "src/ParametersRegistry.sol";
import { IParametersRegistry } from "src/interfaces/IParametersRegistry.sol";
import { WithdrawnValidatorLib } from "src/lib/WithdrawnValidatorLib.sol";
import { ValidatorBalanceLimits } from "src/lib/ValidatorBalanceLimits.sol";

import { Utilities } from "../helpers/Utilities.sol";
import { Fixtures } from "../helpers/Fixtures.sol";

import { Initializable } from "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";

contract ParametersRegistryBaseTest is Test, Utilities, Fixtures {
    address internal admin;
    address internal stranger;

    IParametersRegistry.InitializationData internal defaultInitData;

    ParametersRegistry internal parametersRegistry;

    function setUp() public virtual {
        admin = nextAddress("ADMIN");
        stranger = nextAddress("STRANGER");

        parametersRegistry = new ParametersRegistry({ queueLowestPriority: 5 });

        defaultInitData = IParametersRegistry.InitializationData({
            defaultKeyRemovalCharge: 0.05 ether,
            defaultGeneralDelayedPenaltyAdditionalFine: 0.1 ether,
            defaultKeysLimit: 100_000,
            defaultRewardShare: 8000,
            defaultPerformanceLeeway: 500,
            defaultStrikesLifetime: 6,
            defaultStrikesThreshold: 3,
            defaultQueuePriority: 0,
            defaultQueueMaxDeposits: 10,
            defaultBadPerformancePenalty: 0.1 ether,
            defaultAttestationsWeight: 54,
            defaultBlocksWeight: 8,
            defaultSyncWeight: 2,
            defaultAllowedExitDelay: 1 days,
            defaultExitDelayFee: 0.05 ether,
            defaultMaxElWithdrawalRequestFee: 0.1 ether,
            defaultSlashingPenalty: 1 ether,
            defaultLivenessThreshold: 2500
        });
    }
}

contract ParametersRegistryInitTest is ParametersRegistryBaseTest {
    function test_constructor_ZeroQueueLowestPriority() public {
        ParametersRegistry pr = new ParametersRegistry({ queueLowestPriority: 0 });
        assertEq(pr.QUEUE_LOWEST_PRIORITY(), 0);
    }

    function test_constructor_RevertWhen_InitOnImpl() public {
        vm.expectRevert(Initializable.InvalidInitialization.selector);
        parametersRegistry.initialize(admin, defaultInitData);
    }

    function test_initialize() public {
        _enableInitializers(address(parametersRegistry));

        vm.expectEmit(address(parametersRegistry));
        emit IParametersRegistry.DefaultKeyRemovalChargeSet(defaultInitData.defaultKeyRemovalCharge);
        vm.expectEmit(address(parametersRegistry));
        emit IParametersRegistry.DefaultGeneralDelayedPenaltyAdditionalFineSet(
            defaultInitData.defaultGeneralDelayedPenaltyAdditionalFine
        );
        vm.expectEmit(address(parametersRegistry));
        emit IParametersRegistry.DefaultKeysLimitSet(defaultInitData.defaultKeysLimit);
        vm.expectEmit(address(parametersRegistry));
        emit IParametersRegistry.DefaultRewardShareSet(defaultInitData.defaultRewardShare);
        vm.expectEmit(address(parametersRegistry));
        emit IParametersRegistry.DefaultPerformanceLeewaySet(defaultInitData.defaultPerformanceLeeway);
        vm.expectEmit(address(parametersRegistry));
        emit IParametersRegistry.DefaultStrikesParamsSet(
            defaultInitData.defaultStrikesLifetime,
            defaultInitData.defaultStrikesThreshold
        );
        vm.expectEmit(address(parametersRegistry));
        emit IParametersRegistry.DefaultBadPerformancePenaltySet(defaultInitData.defaultBadPerformancePenalty);
        vm.expectEmit(address(parametersRegistry));
        emit IParametersRegistry.DefaultPerformanceCoefficientsSet(
            defaultInitData.defaultAttestationsWeight,
            defaultInitData.defaultBlocksWeight,
            defaultInitData.defaultSyncWeight
        );
        vm.expectEmit(address(parametersRegistry));
        emit IParametersRegistry.DefaultQueueConfigSet(
            defaultInitData.defaultQueuePriority,
            defaultInitData.defaultQueueMaxDeposits
        );
        vm.expectEmit(address(parametersRegistry));
        emit IParametersRegistry.DefaultAllowedExitDelaySet(defaultInitData.defaultAllowedExitDelay);
        vm.expectEmit(address(parametersRegistry));
        emit IParametersRegistry.DefaultExitDelayFeeSet(defaultInitData.defaultExitDelayFee);
        vm.expectEmit(address(parametersRegistry));
        emit IParametersRegistry.DefaultMaxElWithdrawalRequestFeeSet(defaultInitData.defaultMaxElWithdrawalRequestFee);
        vm.expectEmit(address(parametersRegistry));
        emit IParametersRegistry.DefaultLivenessThresholdSet(defaultInitData.defaultLivenessThreshold);

        parametersRegistry.initialize(admin, defaultInitData);

        assertTrue(parametersRegistry.hasRole(parametersRegistry.DEFAULT_ADMIN_ROLE(), admin));
        assertEq(parametersRegistry.defaultKeyRemovalCharge(), defaultInitData.defaultKeyRemovalCharge);
        assertEq(
            parametersRegistry.defaultGeneralDelayedPenaltyAdditionalFine(),
            defaultInitData.defaultGeneralDelayedPenaltyAdditionalFine
        );
        assertEq(parametersRegistry.defaultKeysLimit(), defaultInitData.defaultKeysLimit);

        (uint256 priority, uint256 maxDeposits) = parametersRegistry.defaultQueueConfig();

        assertEq(priority, defaultInitData.defaultQueuePriority);
        assertEq(maxDeposits, defaultInitData.defaultQueueMaxDeposits);

        assertEq(parametersRegistry.defaultRewardShare(), defaultInitData.defaultRewardShare);
        assertEq(parametersRegistry.defaultPerformanceLeeway(), defaultInitData.defaultPerformanceLeeway);

        (uint256 lifetime, uint256 threshold) = parametersRegistry.defaultStrikesParams();

        assertEq(lifetime, defaultInitData.defaultStrikesLifetime);
        assertEq(threshold, defaultInitData.defaultStrikesThreshold);

        assertEq(parametersRegistry.defaultBadPerformancePenalty(), defaultInitData.defaultBadPerformancePenalty);

        (uint256 attestationsOut, uint256 blocksOut, uint256 syncOut) = parametersRegistry
            .defaultPerformanceCoefficients();

        assertEq(attestationsOut, defaultInitData.defaultAttestationsWeight);
        assertEq(blocksOut, defaultInitData.defaultBlocksWeight);
        assertEq(syncOut, defaultInitData.defaultSyncWeight);

        assertEq(parametersRegistry.defaultAllowedExitDelay(), defaultInitData.defaultAllowedExitDelay);
        assertEq(parametersRegistry.defaultExitDelayFee(), defaultInitData.defaultExitDelayFee);
        assertEq(
            parametersRegistry.defaultMaxElWithdrawalRequestFee(),
            defaultInitData.defaultMaxElWithdrawalRequestFee
        );
        assertEq(parametersRegistry.defaultLivenessThreshold(), defaultInitData.defaultLivenessThreshold);
        assertEq(parametersRegistry.getInitializedVersion(), 4);
    }

    function test_finalizeUpgradeV4() public {
        _enableInitializers(address(parametersRegistry));

        vm.expectEmit(address(parametersRegistry));
        emit IParametersRegistry.DefaultLivenessThresholdSet(2500);
        parametersRegistry.finalizeUpgradeV4(1 ether, 2500);

        assertEq(parametersRegistry.defaultSlashingPenalty(), 1 ether);
        assertEq(parametersRegistry.defaultLivenessThreshold(), 2500);
        assertEq(parametersRegistry.getInitializedVersion(), 4);
    }

    function test_finalizeUpgradeV4_RevertWhen_calledTwice() public {
        _enableInitializers(address(parametersRegistry));
        parametersRegistry.finalizeUpgradeV4(1 ether, 2500);

        vm.expectRevert(Initializable.InvalidInitialization.selector);
        parametersRegistry.finalizeUpgradeV4(1 ether, 2500);
    }

    function test_finalizeUpgradeV4_RevertWhen_InvalidLivenessThreshold() public {
        _enableInitializers(address(parametersRegistry));

        vm.expectRevert(IParametersRegistry.InvalidLivenessThreshold.selector);
        parametersRegistry.finalizeUpgradeV4(1 ether, 10001);
    }

    function test_initialize_RevertWhen_ZeroAdminAddress() public {
        _enableInitializers(address(parametersRegistry));
        vm.expectRevert(IParametersRegistry.ZeroAdminAddress.selector);
        parametersRegistry.initialize(address(0), defaultInitData);
    }

    function test_initialize_RevertWhen_InvalidDefaultRewardShare() public {
        _enableInitializers(address(parametersRegistry));

        IParametersRegistry.InitializationData memory customInitData = defaultInitData;

        customInitData.defaultRewardShare = 10001;

        vm.expectRevert(IParametersRegistry.InvalidRewardShareData.selector);
        parametersRegistry.initialize(admin, customInitData);
    }

    function test_initialize_RevertWhen_ZeroDefaultRewardShare() public {
        _enableInitializers(address(parametersRegistry));

        IParametersRegistry.InitializationData memory customInitData = defaultInitData;
        customInitData.defaultRewardShare = 0;

        vm.expectRevert(IParametersRegistry.InvalidRewardShareData.selector);
        parametersRegistry.initialize(admin, customInitData);
    }

    function test_initialize_RevertWhen_InvalidDefaultPerformanceLeeway() public {
        _enableInitializers(address(parametersRegistry));

        IParametersRegistry.InitializationData memory customInitData = defaultInitData;

        customInitData.defaultPerformanceLeeway = 10001;

        vm.expectRevert(IParametersRegistry.InvalidPerformanceLeewayData.selector);
        parametersRegistry.initialize(admin, customInitData);
    }

    function test_initialize_RevertWhen_InvalidStrikesParams_zeroLifetime() public {
        _enableInitializers(address(parametersRegistry));

        IParametersRegistry.InitializationData memory customInitData = defaultInitData;

        customInitData.defaultStrikesLifetime = 0;
        customInitData.defaultStrikesThreshold = 1;

        vm.expectRevert(IParametersRegistry.InvalidStrikesParams.selector);
        parametersRegistry.initialize(admin, customInitData);
    }

    function test_initialize_RevertWhen_InvalidStrikesParams_zeroThreshold() public {
        _enableInitializers(address(parametersRegistry));

        IParametersRegistry.InitializationData memory customInitData = defaultInitData;

        customInitData.defaultStrikesLifetime = 1;
        customInitData.defaultStrikesThreshold = 0;

        vm.expectRevert(IParametersRegistry.InvalidStrikesParams.selector);
        parametersRegistry.initialize(admin, customInitData);
    }

    function test_initialize_RevertWhen_InvalidPriorityQueueId_QueueIdGreaterThanAllowed() public {
        _enableInitializers(address(parametersRegistry));

        IParametersRegistry.InitializationData memory customInitData = defaultInitData;

        customInitData.defaultQueuePriority = parametersRegistry.QUEUE_LOWEST_PRIORITY() + 1;

        vm.expectRevert(IParametersRegistry.QueueCannotBeUsed.selector);
        parametersRegistry.initialize(admin, customInitData);
    }

    function test_initialize_RevertWhen_ZeroPriorityQueueMaxDeposits() public {
        _enableInitializers(address(parametersRegistry));

        IParametersRegistry.InitializationData memory customInitData = defaultInitData;

        customInitData.defaultQueueMaxDeposits = 0;

        vm.expectRevert(IParametersRegistry.ZeroMaxDeposits.selector);
        parametersRegistry.initialize(admin, customInitData);
    }

    function test_initialize_RevertWhen_InvalidPerformanceCoefficients() public {
        _enableInitializers(address(parametersRegistry));

        IParametersRegistry.InitializationData memory customInitData = defaultInitData;

        customInitData.defaultAttestationsWeight = 0;
        customInitData.defaultBlocksWeight = 0;
        customInitData.defaultSyncWeight = 0;

        vm.expectRevert(IParametersRegistry.InvalidPerformanceCoefficients.selector);
        parametersRegistry.initialize(admin, customInitData);
    }

    function test_initialize_RevertWhen_InvalidDefaultLivenessThreshold() public {
        _enableInitializers(address(parametersRegistry));

        IParametersRegistry.InitializationData memory customInitData = defaultInitData;

        customInitData.defaultLivenessThreshold = 10001;

        vm.expectRevert(IParametersRegistry.InvalidLivenessThreshold.selector);
        parametersRegistry.initialize(admin, customInitData);
    }
}

abstract contract ParametersTest {
    function test_setDefault() public virtual;

    function test_setDefault_FromRoleAdmin() public virtual;

    function test_setDefault_RevertWhen_noRole() public virtual;

    function test_set() public virtual;

    function test_set_FromRoleAdmin() public virtual;

    function test_set_RevertWhen_noRole() public virtual;

    function test_unset() public virtual;

    function test_unset_FromRoleAdmin() public virtual;

    function test_unset_RevertWhen_noRole() public virtual;

    function test_get_usualData() public virtual;

    function test_get_defaultData() public virtual;
}

contract ParametersRegistryBaseTestInitialized is ParametersRegistryBaseTest {
    address roleMember;
    address curveRoleMember;

    function setUp() public virtual override {
        super.setUp();
        _enableInitializers(address(parametersRegistry));
        parametersRegistry.initialize(admin, defaultInitData);
        roleMember = nextAddress("ROLE_MEMBER");
        curveRoleMember = nextAddress("CURVE_ROLE_MEMBER");

        vm.startPrank(admin);
        parametersRegistry.grantRole(parametersRegistry.MANAGE_CURVE_PARAMETERS_ROLE(), curveRoleMember);
        vm.stopPrank();
    }
}

contract ParametersRegistryRewardShareDataTest is ParametersRegistryBaseTestInitialized, ParametersTest {
    function setUp() public virtual override {
        super.setUp();
        vm.startPrank(admin);
        parametersRegistry.grantRole(parametersRegistry.MANAGE_REWARD_SHARE_ROLE(), roleMember);
        vm.stopPrank();
    }

    function test_setDefault() public override {
        _test_set_default(roleMember);
    }

    function test_setDefault_FromRoleAdmin() public override {
        _test_set_default(admin);
    }

    function test_setDefault_RevertWhen_InvalidRewardShareData() public {
        uint256 rewardShare = 70001;

        vm.expectRevert(IParametersRegistry.InvalidRewardShareData.selector);
        vm.prank(admin);
        parametersRegistry.setDefaultRewardShare(rewardShare);
    }

    function test_setDefault_RevertWhen_ZeroRewardShare() public {
        vm.expectRevert(IParametersRegistry.InvalidRewardShareData.selector);
        vm.prank(admin);
        parametersRegistry.setDefaultRewardShare(0);
    }

    function test_setDefault_RevertWhen_noRole() public override {
        uint256 rewardShare = 70001;

        bytes32 role = parametersRegistry.MANAGE_REWARD_SHARE_ROLE();
        expectRoleRevert(stranger, role);
        vm.prank(stranger);
        parametersRegistry.setDefaultRewardShare(rewardShare);
    }

    function test_set() public override {
        _test_set(roleMember);
    }

    function test_set_FromRoleAdmin() public override {
        _test_set(admin);
    }

    function test_set_FromCurveRoleMember() public {
        _test_set(curveRoleMember);
    }

    function test_set_Overwrite() public {
        uint256 curveId = 1;
        IParametersRegistry.KeyNumberValueInterval[] memory first = new IParametersRegistry.KeyNumberValueInterval[](2);
        first[0] = IParametersRegistry.KeyNumberValueInterval(1, 10000);
        first[1] = IParametersRegistry.KeyNumberValueInterval(10, 8000);

        vm.prank(admin);
        parametersRegistry.setRewardShareData(curveId, first);

        IParametersRegistry.KeyNumberValueInterval[] memory second = new IParametersRegistry.KeyNumberValueInterval[](
            1
        );
        second[0] = IParametersRegistry.KeyNumberValueInterval(1, 777);

        vm.prank(admin);
        parametersRegistry.setRewardShareData(curveId, second);

        ParametersRegistry.KeyNumberValueInterval[] memory result = parametersRegistry.getRewardShareData(1);

        assertEq(result.length, 1);
        assertEq(result[0].minKeyNumber, 1);
        assertEq(result[0].value, 777);
    }

    function test_set_RevertWhen_noRole() public override {
        uint256 curveId = 1;
        IParametersRegistry.KeyNumberValueInterval[] memory data = new IParametersRegistry.KeyNumberValueInterval[](2);
        data[0] = IParametersRegistry.KeyNumberValueInterval(1, 10000);
        data[1] = IParametersRegistry.KeyNumberValueInterval(10, 8000);

        bytes32 role = parametersRegistry.MANAGE_REWARD_SHARE_ROLE();
        expectRoleRevert(stranger, role);
        vm.prank(stranger);
        parametersRegistry.setRewardShareData(curveId, data);
    }

    function test_set_RevertWhen_invalidIntervalsSort() public {
        uint256 curveId = 1;
        IParametersRegistry.KeyNumberValueInterval[] memory data = new IParametersRegistry.KeyNumberValueInterval[](3);
        data[0] = IParametersRegistry.KeyNumberValueInterval(1, 10000);
        data[1] = IParametersRegistry.KeyNumberValueInterval(100, 8000);
        data[2] = IParametersRegistry.KeyNumberValueInterval(10, 5000);

        vm.expectRevert(IParametersRegistry.InvalidKeyNumberValueIntervals.selector);
        vm.prank(admin);
        parametersRegistry.setRewardShareData(curveId, data);
    }

    function test_set_RevertWhen_firstIntervalStartsFromNotOne() public {
        uint256 curveId = 1;
        IParametersRegistry.KeyNumberValueInterval[] memory data = new IParametersRegistry.KeyNumberValueInterval[](1);
        data[0] = IParametersRegistry.KeyNumberValueInterval(100, 10000);

        vm.expectRevert(IParametersRegistry.InvalidKeyNumberValueIntervals.selector);
        vm.prank(admin);
        parametersRegistry.setRewardShareData(curveId, data);
    }

    function test_set_RevertWhen_invalidBpValues() public {
        uint256 curveId = 1;
        IParametersRegistry.KeyNumberValueInterval[] memory data = new IParametersRegistry.KeyNumberValueInterval[](2);
        data[0] = IParametersRegistry.KeyNumberValueInterval(1, 100000);
        data[1] = IParametersRegistry.KeyNumberValueInterval(10, 8000);

        vm.expectRevert(IParametersRegistry.InvalidKeyNumberValueIntervals.selector);
        vm.prank(admin);
        parametersRegistry.setRewardShareData(curveId, data);
    }

    function test_set_zeroFirstIntervalValue() public {
        uint256 curveId = 1;
        IParametersRegistry.KeyNumberValueInterval[] memory data = new IParametersRegistry.KeyNumberValueInterval[](2);
        data[0] = IParametersRegistry.KeyNumberValueInterval(1, 0);
        data[1] = IParametersRegistry.KeyNumberValueInterval(10, 8000);

        vm.prank(admin);
        parametersRegistry.setRewardShareData(curveId, data);

        ParametersRegistry.KeyNumberValueInterval[] memory result = parametersRegistry.getRewardShareData(curveId);

        assertEq(result.length, 2);
        assertEq(result[0].minKeyNumber, 1);
        assertEq(result[0].value, 0);
        assertEq(result[1].minKeyNumber, 10);
        assertEq(result[1].value, 8000);
    }

    function test_set_RevertWhen_emptyIntervals() public {
        uint256 curveId = 1;
        IParametersRegistry.KeyNumberValueInterval[] memory data = new IParametersRegistry.KeyNumberValueInterval[](0);

        vm.expectRevert(IParametersRegistry.InvalidKeyNumberValueIntervals.selector);
        vm.prank(admin);
        parametersRegistry.setRewardShareData(curveId, data);
    }

    function test_set_RevertWhen_invalidBpValues_nonFirstItem() public {
        uint256 curveId = 1;
        IParametersRegistry.KeyNumberValueInterval[] memory data = new IParametersRegistry.KeyNumberValueInterval[](2);
        data[0] = IParametersRegistry.KeyNumberValueInterval(1, 8000);
        data[1] = IParametersRegistry.KeyNumberValueInterval(10, 80000);

        vm.expectRevert(IParametersRegistry.InvalidKeyNumberValueIntervals.selector);
        vm.prank(admin);
        parametersRegistry.setRewardShareData(curveId, data);
    }

    function test_unset() public override {
        _test_unset(roleMember);
    }

    function test_unset_FromRoleAdmin() public override {
        _test_unset(admin);
    }

    function test_unset_FromCurveRoleMember() public {
        _test_unset(curveRoleMember);
    }

    function test_unset_RevertWhen_noRole() public override {
        uint256 curveId = 1;

        bytes32 role = parametersRegistry.MANAGE_REWARD_SHARE_ROLE();
        expectRoleRevert(stranger, role);
        vm.prank(stranger);
        parametersRegistry.unsetRewardShareData(curveId);
    }

    function test_get_usualData() public override {
        uint256 curveId = 1;
        IParametersRegistry.KeyNumberValueInterval[] memory data = new IParametersRegistry.KeyNumberValueInterval[](2);
        data[0] = IParametersRegistry.KeyNumberValueInterval(1, 10000);
        data[1] = IParametersRegistry.KeyNumberValueInterval(10, 8000);

        vm.prank(admin);
        parametersRegistry.setRewardShareData(curveId, data);

        IParametersRegistry.KeyNumberValueInterval[] memory dataOut = parametersRegistry.getRewardShareData(curveId);

        assertEq(dataOut.length, data.length);
        for (uint256 i = 0; i < dataOut.length; ++i) {
            assertEq(dataOut[i].minKeyNumber, data[i].minKeyNumber);
            assertEq(dataOut[i].value, data[i].value);
        }
    }

    function test_get_defaultData() public view override {
        uint256 curveId = 10;

        IParametersRegistry.KeyNumberValueInterval[] memory dataOut = parametersRegistry.getRewardShareData(curveId);

        assertEq(dataOut.length, 1);
        assertEq(dataOut[0].minKeyNumber, 1);
        assertEq(dataOut[0].value, defaultInitData.defaultRewardShare);
    }

    function _test_set_default(address from) internal {
        uint256 rewardShare = 700;

        vm.expectEmit(address(parametersRegistry));
        emit IParametersRegistry.DefaultRewardShareSet(rewardShare);
        vm.prank(from);
        parametersRegistry.setDefaultRewardShare(rewardShare);

        assertEq(parametersRegistry.defaultRewardShare(), rewardShare);
    }

    function _test_set(address from) internal {
        uint256 curveId = 1;
        IParametersRegistry.KeyNumberValueInterval[] memory data = new IParametersRegistry.KeyNumberValueInterval[](2);
        data[0] = IParametersRegistry.KeyNumberValueInterval(1, 10000);
        data[1] = IParametersRegistry.KeyNumberValueInterval(10, 8000);

        vm.expectEmit(address(parametersRegistry));
        emit IParametersRegistry.RewardShareDataSet(curveId, data);
        vm.prank(from);
        parametersRegistry.setRewardShareData(curveId, data);
    }

    function _test_unset(address from) internal {
        uint256 curveId = 1;
        IParametersRegistry.KeyNumberValueInterval[] memory data = new IParametersRegistry.KeyNumberValueInterval[](2);
        data[0] = IParametersRegistry.KeyNumberValueInterval(1, 10000);
        data[1] = IParametersRegistry.KeyNumberValueInterval(10, 8000);

        vm.prank(from);
        parametersRegistry.setRewardShareData(curveId, data);

        IParametersRegistry.KeyNumberValueInterval[] memory dataOut = parametersRegistry.getRewardShareData(curveId);

        assertEq(dataOut.length, data.length);
        for (uint256 i = 0; i < dataOut.length; ++i) {
            assertEq(dataOut[i].minKeyNumber, data[i].minKeyNumber);
            assertEq(dataOut[i].value, data[i].value);
        }

        vm.prank(from);
        parametersRegistry.unsetRewardShareData(curveId);

        dataOut = parametersRegistry.getRewardShareData(curveId);
        assertEq(dataOut.length, 1);
        assertEq(dataOut[0].minKeyNumber, 1);
        assertEq(dataOut[0].value, defaultInitData.defaultRewardShare);
    }
}

contract ParametersRegistryPerformanceLeewayDataTest is ParametersRegistryBaseTestInitialized, ParametersTest {
    function setUp() public virtual override {
        super.setUp();
        vm.startPrank(admin);
        parametersRegistry.grantRole(parametersRegistry.MANAGE_PERFORMANCE_PARAMETERS_ROLE(), roleMember);
        vm.stopPrank();
    }

    function test_setDefault() public override {
        _test_set_default(roleMember);
    }

    function test_setDefault_FromRoleAdmin() public override {
        _test_set_default(admin);
    }

    function test_setDefault_RevertWhen_noRole() public override {
        uint256 leeway = 700;

        bytes32 role = parametersRegistry.MANAGE_PERFORMANCE_PARAMETERS_ROLE();
        expectRoleRevert(stranger, role);
        vm.prank(stranger);
        parametersRegistry.setDefaultPerformanceLeeway(leeway);
    }

    function test_setDefault_RevertWhen_InvalidRewardShareData() public {
        uint256 leeway = 20001;
        vm.expectRevert(IParametersRegistry.InvalidPerformanceLeewayData.selector);
        vm.prank(admin);
        parametersRegistry.setDefaultPerformanceLeeway(leeway);
    }

    function test_set() public override {
        _test_set(roleMember);
    }

    function test_set_FromRoleAdmin() public override {
        _test_set(admin);
    }

    function test_set_FromCurveRoleMember() public {
        _test_set(curveRoleMember);
    }

    function test_set_Overwrite() public {
        uint256 curveId = 1;
        IParametersRegistry.KeyNumberValueInterval[] memory first = new IParametersRegistry.KeyNumberValueInterval[](2);
        first[0] = IParametersRegistry.KeyNumberValueInterval(1, 10000);
        first[1] = IParametersRegistry.KeyNumberValueInterval(10, 8000);

        vm.prank(admin);
        parametersRegistry.setPerformanceLeewayData(curveId, first);

        IParametersRegistry.KeyNumberValueInterval[] memory second = new IParametersRegistry.KeyNumberValueInterval[](
            1
        );
        second[0] = IParametersRegistry.KeyNumberValueInterval(1, 777);

        vm.prank(admin);
        parametersRegistry.setPerformanceLeewayData(curveId, second);

        ParametersRegistry.KeyNumberValueInterval[] memory result = parametersRegistry.getPerformanceLeewayData(1);

        assertEq(result.length, 1);
        assertEq(result[0].minKeyNumber, 1);
        assertEq(result[0].value, 777);
    }

    function test_set_RevertWhen_noRole() public override {
        uint256 curveId = 1;
        IParametersRegistry.KeyNumberValueInterval[] memory data = new IParametersRegistry.KeyNumberValueInterval[](2);
        data[0] = IParametersRegistry.KeyNumberValueInterval(1, 500);
        data[1] = IParametersRegistry.KeyNumberValueInterval(100, 400);

        bytes32 role = parametersRegistry.MANAGE_PERFORMANCE_PARAMETERS_ROLE();
        expectRoleRevert(stranger, role);
        vm.prank(stranger);
        parametersRegistry.setPerformanceLeewayData(curveId, data);
    }

    function test_set_RevertWhen_invalidIntervalsSort() public {
        uint256 curveId = 1;
        IParametersRegistry.KeyNumberValueInterval[] memory data = new IParametersRegistry.KeyNumberValueInterval[](3);
        data[0] = IParametersRegistry.KeyNumberValueInterval(1, 500);
        data[1] = IParametersRegistry.KeyNumberValueInterval(100, 400);
        data[2] = IParametersRegistry.KeyNumberValueInterval(10, 300);

        vm.expectRevert(IParametersRegistry.InvalidKeyNumberValueIntervals.selector);
        vm.prank(admin);
        parametersRegistry.setPerformanceLeewayData(curveId, data);
    }

    function test_set_RevertWhen_firstIntervalStartsFromNotOne() public {
        uint256 curveId = 1;
        IParametersRegistry.KeyNumberValueInterval[] memory data = new IParametersRegistry.KeyNumberValueInterval[](1);
        data[0] = IParametersRegistry.KeyNumberValueInterval(100, 10000);

        vm.expectRevert(IParametersRegistry.InvalidKeyNumberValueIntervals.selector);
        vm.prank(admin);
        parametersRegistry.setPerformanceLeewayData(curveId, data);
    }

    function test_set_RevertWhen_invalidBpValues() public {
        uint256 curveId = 1;
        IParametersRegistry.KeyNumberValueInterval[] memory data = new IParametersRegistry.KeyNumberValueInterval[](2);
        data[0] = IParametersRegistry.KeyNumberValueInterval(1, 100000);
        data[1] = IParametersRegistry.KeyNumberValueInterval(10, 8000);

        vm.expectRevert(IParametersRegistry.InvalidKeyNumberValueIntervals.selector);
        vm.prank(admin);
        parametersRegistry.setPerformanceLeewayData(curveId, data);
    }

    function test_set_zeroFirstIntervalValue() public {
        uint256 curveId = 1;
        IParametersRegistry.KeyNumberValueInterval[] memory data = new IParametersRegistry.KeyNumberValueInterval[](2);
        data[0] = IParametersRegistry.KeyNumberValueInterval(1, 0);
        data[1] = IParametersRegistry.KeyNumberValueInterval(10, 8000);

        vm.prank(admin);
        parametersRegistry.setPerformanceLeewayData(curveId, data);

        IParametersRegistry.KeyNumberValueInterval[] memory dataOut = parametersRegistry.getPerformanceLeewayData(
            curveId
        );

        assertEq(dataOut.length, data.length);
        for (uint256 i = 0; i < dataOut.length; ++i) {
            assertEq(dataOut[i].minKeyNumber, data[i].minKeyNumber);
            assertEq(dataOut[i].value, data[i].value);
        }
    }

    function test_set_RevertWhen_emptyIntervals() public {
        uint256 curveId = 1;
        IParametersRegistry.KeyNumberValueInterval[] memory data = new IParametersRegistry.KeyNumberValueInterval[](0);

        vm.expectRevert(IParametersRegistry.InvalidKeyNumberValueIntervals.selector);
        vm.prank(admin);
        parametersRegistry.setPerformanceLeewayData(curveId, data);
    }

    function test_unset() public override {
        _test_unset(roleMember);
    }

    function test_unset_FromRoleAdmin() public override {
        _test_unset(admin);
    }

    function test_unset_FromCurveRoleMember() public {
        _test_unset(curveRoleMember);
    }

    function test_unset_RevertWhen_noRole() public override {
        uint256 curveId = 1;

        bytes32 role = parametersRegistry.MANAGE_PERFORMANCE_PARAMETERS_ROLE();
        expectRoleRevert(stranger, role);
        vm.prank(stranger);
        parametersRegistry.unsetPerformanceLeewayData(curveId);
    }

    function test_get_usualData() public override {
        uint256 curveId = 1;
        IParametersRegistry.KeyNumberValueInterval[] memory data = new IParametersRegistry.KeyNumberValueInterval[](2);
        data[0] = IParametersRegistry.KeyNumberValueInterval(1, 500);
        data[1] = IParametersRegistry.KeyNumberValueInterval(100, 400);

        vm.prank(admin);
        parametersRegistry.setPerformanceLeewayData(curveId, data);

        IParametersRegistry.KeyNumberValueInterval[] memory dataOut = parametersRegistry.getPerformanceLeewayData(
            curveId
        );

        assertEq(dataOut.length, data.length);
        for (uint256 i = 0; i < dataOut.length; ++i) {
            assertEq(dataOut[i].minKeyNumber, data[i].minKeyNumber);
            assertEq(dataOut[i].value, data[i].value);
        }
    }

    function test_get_defaultData() public view override {
        uint256 curveId = 10;

        IParametersRegistry.KeyNumberValueInterval[] memory dataOut = parametersRegistry.getPerformanceLeewayData(
            curveId
        );

        assertEq(dataOut.length, 1);
        assertEq(dataOut[0].minKeyNumber, 1);
        assertEq(dataOut[0].value, defaultInitData.defaultPerformanceLeeway);
    }

    function _test_set_default(address from) internal {
        uint256 leeway = 700;

        vm.expectEmit(address(parametersRegistry));
        emit IParametersRegistry.DefaultPerformanceLeewaySet(leeway);
        vm.prank(from);
        parametersRegistry.setDefaultPerformanceLeeway(leeway);

        assertEq(parametersRegistry.defaultPerformanceLeeway(), leeway);
    }

    function _test_set(address from) internal {
        uint256 curveId = 1;
        IParametersRegistry.KeyNumberValueInterval[] memory data = new IParametersRegistry.KeyNumberValueInterval[](2);
        data[0] = IParametersRegistry.KeyNumberValueInterval(1, 500);
        data[1] = IParametersRegistry.KeyNumberValueInterval(100, 400);

        vm.expectEmit(address(parametersRegistry));
        emit IParametersRegistry.PerformanceLeewayDataSet(curveId, data);
        vm.prank(from);
        parametersRegistry.setPerformanceLeewayData(curveId, data);
    }

    function _test_unset(address from) internal {
        uint256 curveId = 1;
        IParametersRegistry.KeyNumberValueInterval[] memory data = new IParametersRegistry.KeyNumberValueInterval[](2);
        data[0] = IParametersRegistry.KeyNumberValueInterval(1, 450);
        data[1] = IParametersRegistry.KeyNumberValueInterval(100, 400);

        vm.prank(from);
        parametersRegistry.setPerformanceLeewayData(curveId, data);

        IParametersRegistry.KeyNumberValueInterval[] memory dataOut = parametersRegistry.getPerformanceLeewayData(
            curveId
        );

        assertEq(dataOut.length, data.length);
        for (uint256 i = 0; i < dataOut.length; ++i) {
            assertEq(dataOut[i].minKeyNumber, data[i].minKeyNumber);
            assertEq(dataOut[i].value, data[i].value);
        }

        vm.prank(from);
        parametersRegistry.unsetPerformanceLeewayData(curveId);

        dataOut = parametersRegistry.getPerformanceLeewayData(curveId);

        assertEq(dataOut.length, 1);
        assertEq(dataOut[0].minKeyNumber, 1);
        assertEq(dataOut[0].value, defaultInitData.defaultPerformanceLeeway);
    }
}

contract ParametersRegistryKeyRemovalChargeTest is ParametersRegistryBaseTestInitialized, ParametersTest {
    function setUp() public virtual override {
        super.setUp();
        vm.startPrank(admin);
        parametersRegistry.grantRole(parametersRegistry.MANAGE_GENERAL_PENALTIES_AND_CHARGES_ROLE(), roleMember);
        vm.stopPrank();
    }

    function test_setDefault() public override {
        _test_set_default(roleMember);
    }

    function test_setDefault_FromRoleAdmin() public override {
        _test_set_default(admin);
    }

    function test_setDefault_RevertWhen_noRole() public override {
        uint256 charge = 1 ether;

        bytes32 role = parametersRegistry.MANAGE_GENERAL_PENALTIES_AND_CHARGES_ROLE();
        expectRoleRevert(stranger, role);
        vm.prank(stranger);
        parametersRegistry.setDefaultKeyRemovalCharge(charge);
    }

    function test_set() public override {
        _test_set(roleMember);
    }

    function test_set_FromRoleAdmin() public override {
        _test_set(admin);
    }

    function test_set_FromCurveRoleMember() public {
        _test_set(curveRoleMember);
    }

    function test_set_RevertWhen_noRole() public override {
        uint256 curveId = 1;
        uint256 charge = 1 ether;

        bytes32 role = parametersRegistry.MANAGE_GENERAL_PENALTIES_AND_CHARGES_ROLE();
        expectRoleRevert(stranger, role);
        vm.prank(stranger);
        parametersRegistry.setKeyRemovalCharge(curveId, charge);
    }

    function test_unset() public override {
        _test_unset(roleMember);
    }

    function test_unset_FromRoleAdmin() public override {
        _test_unset(admin);
    }

    function test_unset_FromCurveRoleMember() public {
        _test_unset(curveRoleMember);
    }

    function test_unset_RevertWhen_noRole() public override {
        uint256 curveId = 1;

        bytes32 role = parametersRegistry.MANAGE_GENERAL_PENALTIES_AND_CHARGES_ROLE();
        expectRoleRevert(stranger, role);
        vm.prank(stranger);
        parametersRegistry.unsetKeyRemovalCharge(curveId);
    }

    function test_get_usualData() public override {
        uint256 curveId = 1;
        uint256 charge = 1 ether;

        vm.prank(admin);
        parametersRegistry.setKeyRemovalCharge(curveId, charge);

        uint256 chargeOut = parametersRegistry.getKeyRemovalCharge(curveId);

        assertEq(chargeOut, charge);
    }

    function test_get_defaultData() public view override {
        uint256 curveId = 10;
        uint256 chargeOut = parametersRegistry.getKeyRemovalCharge(curveId);

        assertEq(chargeOut, defaultInitData.defaultKeyRemovalCharge);
    }

    function _test_set_default(address from) internal {
        uint256 charge = 1 ether;

        vm.expectEmit(address(parametersRegistry));
        emit IParametersRegistry.DefaultKeyRemovalChargeSet(charge);
        vm.prank(from);
        parametersRegistry.setDefaultKeyRemovalCharge(charge);

        assertEq(parametersRegistry.defaultKeyRemovalCharge(), charge);
    }

    function _test_set(address from) internal {
        uint256 curveId = 1;
        uint256 charge = 1 ether;

        vm.expectEmit(address(parametersRegistry));
        emit IParametersRegistry.KeyRemovalChargeSet(curveId, charge);
        vm.prank(from);
        parametersRegistry.setKeyRemovalCharge(curveId, charge);
    }

    function _test_unset(address from) internal {
        uint256 curveId = 1;
        uint256 charge = 1 ether;

        vm.prank(from);
        parametersRegistry.setKeyRemovalCharge(curveId, charge);

        uint256 chargeOut = parametersRegistry.getKeyRemovalCharge(curveId);

        assertEq(chargeOut, charge);

        vm.prank(from);
        parametersRegistry.unsetKeyRemovalCharge(curveId);

        chargeOut = parametersRegistry.getKeyRemovalCharge(curveId);

        assertEq(chargeOut, defaultInitData.defaultKeyRemovalCharge);
    }
}

contract ParametersRegistryGeneralDelayedPenaltyAdditionalFineTest is
    ParametersRegistryBaseTestInitialized,
    ParametersTest
{
    function setUp() public virtual override {
        super.setUp();
        vm.startPrank(admin);
        parametersRegistry.grantRole(parametersRegistry.MANAGE_GENERAL_PENALTIES_AND_CHARGES_ROLE(), roleMember);
        vm.stopPrank();
    }

    function test_setDefault() public override {
        _test_set_default(roleMember);
    }

    function test_setDefault_FromRoleAdmin() public override {
        _test_set_default(admin);
    }

    function test_setDefault_RevertWhen_noRole() public override {
        uint256 fine = 1 ether;

        bytes32 role = parametersRegistry.MANAGE_GENERAL_PENALTIES_AND_CHARGES_ROLE();
        expectRoleRevert(stranger, role);
        vm.prank(stranger);
        parametersRegistry.setDefaultGeneralDelayedPenaltyAdditionalFine(fine);
    }

    function test_set() public override {
        _test_set(roleMember);
    }

    function test_set_FromRoleAdmin() public override {
        _test_set(admin);
    }

    function test_set_FromCurveRoleMember() public {
        _test_set(curveRoleMember);
    }

    function test_set_RevertWhen_noRole() public override {
        uint256 curveId = 1;
        uint256 fine = 1 ether;

        bytes32 role = parametersRegistry.MANAGE_GENERAL_PENALTIES_AND_CHARGES_ROLE();
        expectRoleRevert(stranger, role);
        vm.prank(stranger);
        parametersRegistry.setGeneralDelayedPenaltyAdditionalFine(curveId, fine);
    }

    function test_unset() public override {
        _test_unset(roleMember);
    }

    function test_unset_FromRoleAdmin() public override {
        _test_unset(admin);
    }

    function test_unset_FromCurveRoleMember() public {
        _test_unset(curveRoleMember);
    }

    function test_unset_RevertWhen_noRole() public override {
        uint256 curveId = 1;

        bytes32 role = parametersRegistry.MANAGE_GENERAL_PENALTIES_AND_CHARGES_ROLE();
        expectRoleRevert(stranger, role);
        vm.prank(stranger);
        parametersRegistry.unsetGeneralDelayedPenaltyAdditionalFine(curveId);
    }

    function test_get_usualData() public override {
        uint256 curveId = 1;
        uint256 fine = 1 ether;

        vm.prank(admin);
        parametersRegistry.setGeneralDelayedPenaltyAdditionalFine(curveId, fine);

        uint256 fineOut = parametersRegistry.getGeneralDelayedPenaltyAdditionalFine(curveId);

        assertEq(fineOut, fine);
    }

    function test_get_defaultData() public view override {
        uint256 curveId = 10;
        uint256 fineOut = parametersRegistry.getGeneralDelayedPenaltyAdditionalFine(curveId);

        assertEq(fineOut, defaultInitData.defaultGeneralDelayedPenaltyAdditionalFine);
    }

    function _test_set_default(address from) internal {
        uint256 fine = 1 ether;

        vm.expectEmit(address(parametersRegistry));
        emit IParametersRegistry.DefaultGeneralDelayedPenaltyAdditionalFineSet(fine);
        vm.prank(from);
        parametersRegistry.setDefaultGeneralDelayedPenaltyAdditionalFine(fine);

        assertEq(parametersRegistry.defaultGeneralDelayedPenaltyAdditionalFine(), fine);
    }

    function _test_set(address from) internal {
        uint256 curveId = 1;
        uint256 fine = 1 ether;

        vm.expectEmit(address(parametersRegistry));
        emit IParametersRegistry.GeneralDelayedPenaltyAdditionalFineSet(curveId, fine);
        vm.prank(from);
        parametersRegistry.setGeneralDelayedPenaltyAdditionalFine(curveId, fine);
    }

    function _test_unset(address from) internal {
        uint256 curveId = 1;
        uint256 fine = 1 ether;

        vm.prank(from);
        parametersRegistry.setGeneralDelayedPenaltyAdditionalFine(curveId, fine);

        uint256 fineOut = parametersRegistry.getGeneralDelayedPenaltyAdditionalFine(curveId);

        assertEq(fineOut, fine);

        vm.prank(from);
        parametersRegistry.unsetGeneralDelayedPenaltyAdditionalFine(curveId);

        fineOut = parametersRegistry.getGeneralDelayedPenaltyAdditionalFine(curveId);

        assertEq(fineOut, defaultInitData.defaultGeneralDelayedPenaltyAdditionalFine);
    }
}

contract ParametersRegistryKeysLimitTest is ParametersRegistryBaseTestInitialized, ParametersTest {
    function setUp() public virtual override {
        super.setUp();
        vm.startPrank(admin);
        parametersRegistry.grantRole(parametersRegistry.MANAGE_KEYS_LIMIT_ROLE(), roleMember);
        vm.stopPrank();
    }

    function test_setDefault() public override {
        _test_set_default(roleMember);
    }

    function test_setDefault_FromRoleAdmin() public override {
        _test_set_default(admin);
    }

    function test_setDefault_RevertWhen_noRole() public override {
        uint256 limit = 1000;

        bytes32 role = parametersRegistry.MANAGE_KEYS_LIMIT_ROLE();
        expectRoleRevert(stranger, role);
        vm.prank(stranger);
        parametersRegistry.setDefaultKeysLimit(limit);
    }

    function test_set() public override {
        _test_set(roleMember);
    }

    function test_set_FromRoleAdmin() public override {
        _test_set(admin);
    }

    function test_set_FromCurveRoleMember() public {
        _test_set(curveRoleMember);
    }

    function test_set_RevertWhen_noRole() public override {
        uint256 curveId = 1;
        uint256 limit = 1000;

        bytes32 role = parametersRegistry.MANAGE_KEYS_LIMIT_ROLE();
        expectRoleRevert(stranger, role);
        vm.prank(stranger);
        parametersRegistry.setKeysLimit(curveId, limit);
    }

    function test_unset() public override {
        _test_unset(roleMember);
    }

    function test_unset_FromRoleAdmin() public override {
        _test_unset(admin);
    }

    function test_unset_FromCurveRoleMember() public {
        _test_unset(curveRoleMember);
    }

    function test_unset_RevertWhen_noRole() public override {
        uint256 curveId = 1;

        bytes32 role = parametersRegistry.MANAGE_KEYS_LIMIT_ROLE();
        expectRoleRevert(stranger, role);
        vm.prank(stranger);
        parametersRegistry.unsetKeysLimit(curveId);
    }

    function test_get_usualData() public override {
        uint256 curveId = 1;
        uint256 limit = 1000;

        vm.prank(admin);
        parametersRegistry.setKeysLimit(curveId, limit);

        uint256 limitOut = parametersRegistry.getKeysLimit(curveId);

        assertEq(limitOut, limit);
    }

    function test_get_defaultData() public view override {
        uint256 curveId = 10;
        uint256 limitOut = parametersRegistry.getKeysLimit(curveId);

        assertEq(limitOut, defaultInitData.defaultKeysLimit);
    }

    function _test_set_default(address from) internal {
        uint256 limit = 1000;

        vm.expectEmit(address(parametersRegistry));
        emit IParametersRegistry.DefaultKeysLimitSet(limit);
        vm.prank(from);
        parametersRegistry.setDefaultKeysLimit(limit);

        assertEq(parametersRegistry.defaultKeysLimit(), limit);
    }

    function _test_set(address from) internal {
        uint256 curveId = 1;
        uint256 limit = 1000;

        vm.expectEmit(address(parametersRegistry));
        emit IParametersRegistry.KeysLimitSet(curveId, limit);
        vm.prank(from);
        parametersRegistry.setKeysLimit(curveId, limit);
    }

    function _test_unset(address from) internal {
        uint256 curveId = 1;
        uint256 limit = 1000;

        vm.prank(from);
        parametersRegistry.setKeysLimit(curveId, limit);

        uint256 limitOut = parametersRegistry.getKeysLimit(curveId);

        assertEq(limitOut, limit);

        vm.prank(from);
        parametersRegistry.unsetKeysLimit(curveId);

        limitOut = parametersRegistry.getKeysLimit(curveId);

        assertEq(limitOut, defaultInitData.defaultKeysLimit);
    }
}

contract ParametersRegistryStrikesParamsTest is ParametersRegistryBaseTestInitialized, ParametersTest {
    function setUp() public virtual override {
        super.setUp();
        vm.startPrank(admin);
        parametersRegistry.grantRole(parametersRegistry.MANAGE_PERFORMANCE_PARAMETERS_ROLE(), roleMember);
        vm.stopPrank();
    }

    function test_setDefault() public override {
        _test_set_default(roleMember);
    }

    function test_setDefault_FromRoleAdmin() public override {
        _test_set_default(admin);
    }

    function test_setDefault_RevertWhen_zeroLifetime() public {
        uint256 lifetime = 0;
        uint256 threshold = 1;

        vm.expectRevert(IParametersRegistry.InvalidStrikesParams.selector);
        vm.prank(admin);
        parametersRegistry.setDefaultStrikesParams(lifetime, threshold);
    }

    function test_setDefault_RevertWhen_zeroThreshold() public {
        uint256 lifetime = 1;
        uint256 threshold = 0;

        vm.expectRevert(IParametersRegistry.InvalidStrikesParams.selector);
        vm.prank(admin);
        parametersRegistry.setDefaultStrikesParams(lifetime, threshold);
    }

    function test_setDefault_RevertWhen_noRole() public override {
        uint256 lifetime = 12;
        uint256 threshold = 6;

        bytes32 role = parametersRegistry.MANAGE_PERFORMANCE_PARAMETERS_ROLE();
        expectRoleRevert(stranger, role);
        vm.prank(stranger);
        parametersRegistry.setDefaultStrikesParams(lifetime, threshold);
    }

    function test_set() public override {
        _test_set(roleMember);
    }

    function test_set_FromRoleAdmin() public override {
        _test_set(admin);
    }

    function test_set_FromCurveRoleMember() public {
        _test_set(curveRoleMember);
    }

    function test_set_RevertWhen_zeroLifetime() public {
        uint256 curveId = 1;
        uint256 lifetime = 0;
        uint256 threshold = 0;

        vm.expectRevert(IParametersRegistry.InvalidStrikesParams.selector);
        vm.prank(admin);
        parametersRegistry.setStrikesParams(curveId, lifetime, threshold);
    }

    function test_set_RevertWhen_zeroThreshold() public {
        uint256 curveId = 1;
        uint256 lifetime = 1;
        uint256 threshold = 0;

        vm.expectRevert(IParametersRegistry.InvalidStrikesParams.selector);
        vm.prank(admin);
        parametersRegistry.setStrikesParams(curveId, lifetime, threshold);
    }

    function test_set_RevertWhen_noRole() public override {
        uint256 curveId = 1;
        uint256 lifetime = 3;
        uint256 threshold = 2;

        bytes32 role = parametersRegistry.MANAGE_PERFORMANCE_PARAMETERS_ROLE();
        expectRoleRevert(stranger, role);
        vm.prank(stranger);
        parametersRegistry.setStrikesParams(curveId, lifetime, threshold);
    }

    function test_unset() public override {
        _test_unset(roleMember);
    }

    function test_unset_FromRoleAdmin() public override {
        _test_unset(admin);
    }

    function test_unset_FromCurveRoleMember() public {
        _test_unset(curveRoleMember);
    }

    function test_unset_RevertWhen_noRole() public override {
        uint256 curveId = 1;

        bytes32 role = parametersRegistry.MANAGE_PERFORMANCE_PARAMETERS_ROLE();
        expectRoleRevert(stranger, role);
        vm.prank(stranger);
        parametersRegistry.unsetStrikesParams(curveId);
    }

    function test_get_usualData() public override {
        uint256 curveId = 1;
        uint256 lifetime = 3;
        uint256 threshold = 2;

        vm.prank(admin);
        parametersRegistry.setStrikesParams(curveId, lifetime, threshold);

        (uint256 lifetimeOut, uint256 thresholdOut) = parametersRegistry.getStrikesParams(curveId);

        assertEq(lifetimeOut, lifetime);
        assertEq(thresholdOut, threshold);
    }

    function test_get_defaultData() public view override {
        uint256 curveId = 10;
        (uint256 lifetimeOut, uint256 thresholdOut) = parametersRegistry.getStrikesParams(curveId);

        assertEq(lifetimeOut, defaultInitData.defaultStrikesLifetime);
        assertEq(thresholdOut, defaultInitData.defaultStrikesThreshold);
    }

    function _test_set_default(address from) internal {
        uint256 lifetime = 12;
        uint256 threshold = 6;

        vm.expectEmit(address(parametersRegistry));
        emit IParametersRegistry.DefaultStrikesParamsSet(lifetime, threshold);
        vm.prank(from);
        parametersRegistry.setDefaultStrikesParams(lifetime, threshold);

        (uint256 lifetimeOut, uint256 thresholdOut) = parametersRegistry.defaultStrikesParams();

        assertEq(lifetimeOut, lifetime);
        assertEq(thresholdOut, threshold);
    }

    function _test_set(address from) internal {
        uint256 curveId = 1;
        uint256 lifetime = 8;
        uint256 threshold = 2;

        vm.expectEmit(address(parametersRegistry));
        emit IParametersRegistry.StrikesParamsSet(curveId, lifetime, threshold);
        vm.prank(from);
        parametersRegistry.setStrikesParams(curveId, lifetime, threshold);
    }

    function _test_unset(address from) internal {
        uint256 curveId = 1;
        uint256 lifetime = 3;
        uint256 threshold = 2;

        vm.prank(from);
        parametersRegistry.setStrikesParams(curveId, lifetime, threshold);

        (uint256 lifetimeOut, uint256 thresholdOut) = parametersRegistry.getStrikesParams(curveId);

        assertEq(lifetimeOut, lifetime);
        assertEq(thresholdOut, threshold);

        vm.prank(from);
        parametersRegistry.unsetStrikesParams(curveId);

        (lifetimeOut, thresholdOut) = parametersRegistry.getStrikesParams(curveId);

        assertEq(lifetimeOut, defaultInitData.defaultStrikesLifetime);
        assertEq(thresholdOut, defaultInitData.defaultStrikesThreshold);
    }
}

contract ParametersRegistryBadPerformancePenaltyTest is ParametersRegistryBaseTestInitialized, ParametersTest {
    function setUp() public virtual override {
        super.setUp();
        vm.startPrank(admin);
        parametersRegistry.grantRole(parametersRegistry.MANAGE_PERFORMANCE_PARAMETERS_ROLE(), roleMember);
        vm.stopPrank();
    }

    function test_setDefault() public override {
        _test_set_default(roleMember);
    }

    function test_setDefault_FromRoleAdmin() public override {
        _test_set_default(admin);
    }

    function test_setDefault_RevertWhen_noRole() public override {
        uint256 penalty = 1 ether;

        bytes32 role = parametersRegistry.MANAGE_PERFORMANCE_PARAMETERS_ROLE();
        expectRoleRevert(stranger, role);
        vm.prank(stranger);
        parametersRegistry.setDefaultBadPerformancePenalty(penalty);
    }

    function test_set() public override {
        _test_set(roleMember);
    }

    function test_set_FromRoleAdmin() public override {
        _test_set(admin);
    }

    function test_set_FromCurveRoleMember() public {
        _test_set(curveRoleMember);
    }

    function test_set_RevertWhen_noRole() public override {
        uint256 curveId = 1;
        uint256 penalty = 1 ether;

        bytes32 role = parametersRegistry.MANAGE_PERFORMANCE_PARAMETERS_ROLE();
        expectRoleRevert(stranger, role);
        vm.prank(stranger);
        parametersRegistry.setBadPerformancePenalty(curveId, penalty);
    }

    function test_unset() public override {
        _test_unset(roleMember);
    }

    function test_unset_FromRoleAdmin() public override {
        _test_unset(admin);
    }

    function test_unset_FromCurveRoleMember() public {
        _test_unset(curveRoleMember);
    }

    function test_unset_RevertWhen_noRole() public override {
        uint256 curveId = 1;

        bytes32 role = parametersRegistry.MANAGE_PERFORMANCE_PARAMETERS_ROLE();
        expectRoleRevert(stranger, role);
        vm.prank(stranger);
        parametersRegistry.unsetBadPerformancePenalty(curveId);
    }

    function test_get_usualData() public override {
        uint256 curveId = 1;
        uint256 expectedPenalty = 1 ether;

        vm.prank(admin);
        parametersRegistry.setBadPerformancePenalty(curveId, expectedPenalty);

        uint256 penalty = parametersRegistry.getBadPerformancePenalty(curveId);

        assertEq(penalty, expectedPenalty);
    }

    function test_get_defaultData() public view override {
        uint256 curveId = 10;
        uint256 penalty = parametersRegistry.getBadPerformancePenalty(curveId);

        assertEq(penalty, defaultInitData.defaultBadPerformancePenalty);
    }

    function _test_set_default(address from) internal {
        uint256 penalty = 1 ether;

        vm.expectEmit(address(parametersRegistry));
        emit IParametersRegistry.DefaultBadPerformancePenaltySet(penalty);
        vm.prank(from);
        parametersRegistry.setDefaultBadPerformancePenalty(penalty);

        assertEq(parametersRegistry.defaultBadPerformancePenalty(), penalty);
    }

    function _test_set(address from) internal {
        uint256 curveId = 1;
        uint256 penalty = 1 ether;

        vm.expectEmit(address(parametersRegistry));
        emit IParametersRegistry.BadPerformancePenaltySet(curveId, penalty);
        vm.prank(from);
        parametersRegistry.setBadPerformancePenalty(curveId, penalty);

        assertEq(parametersRegistry.getBadPerformancePenalty(curveId), penalty);
    }

    function _test_unset(address from) internal {
        uint256 curveId = 1;
        uint256 expectedPenalty = 1 ether;

        vm.prank(from);
        parametersRegistry.setBadPerformancePenalty(curveId, expectedPenalty);

        uint256 penalty = parametersRegistry.getBadPerformancePenalty(curveId);

        assertEq(penalty, expectedPenalty);

        vm.prank(from);
        parametersRegistry.unsetBadPerformancePenalty(curveId);

        penalty = parametersRegistry.getBadPerformancePenalty(curveId);

        assertEq(penalty, defaultInitData.defaultBadPerformancePenalty);
    }
}

contract ParametersRegistrySlashingPenaltyTest is ParametersRegistryBaseTestInitialized {
    uint256 internal constant PENALTY = 2 ether;

    function setUp() public virtual override {
        super.setUp();
        vm.startPrank(admin);
        parametersRegistry.grantRole(parametersRegistry.MANAGE_GENERAL_PENALTIES_AND_CHARGES_ROLE(), roleMember);
        vm.stopPrank();
    }

    function test_setDefault() public {
        _test_set_default(admin);
    }

    function test_setDefault_RevertWhen_noRole() public {
        bytes32 role = parametersRegistry.DEFAULT_ADMIN_ROLE();
        expectRoleRevert(stranger, role);
        vm.prank(stranger);
        parametersRegistry.setDefaultSlashingPenalty(PENALTY);
    }

    function test_setDefault_RevertWhen_generalPenaltiesRole() public {
        bytes32 role = parametersRegistry.DEFAULT_ADMIN_ROLE();
        expectRoleRevert(roleMember, role);
        vm.prank(roleMember);
        parametersRegistry.setDefaultSlashingPenalty(PENALTY);
    }

    function test_setDefault_RevertWhen_curveParametersRole() public {
        bytes32 role = parametersRegistry.DEFAULT_ADMIN_ROLE();
        expectRoleRevert(curveRoleMember, role);
        vm.prank(curveRoleMember);
        parametersRegistry.setDefaultSlashingPenalty(PENALTY);
    }

    function test_set() public {
        _test_set(admin);
    }

    function test_set_RevertWhen_noRole() public {
        bytes32 role = parametersRegistry.DEFAULT_ADMIN_ROLE();
        expectRoleRevert(stranger, role);
        vm.prank(stranger);
        parametersRegistry.setSlashingPenalty(1, PENALTY);
    }

    function test_set_RevertWhen_generalPenaltiesRole() public {
        bytes32 role = parametersRegistry.DEFAULT_ADMIN_ROLE();
        expectRoleRevert(roleMember, role);
        vm.prank(roleMember);
        parametersRegistry.setSlashingPenalty(1, PENALTY);
    }

    function test_set_RevertWhen_curveParametersRole() public {
        bytes32 role = parametersRegistry.DEFAULT_ADMIN_ROLE();
        expectRoleRevert(curveRoleMember, role);
        vm.prank(curveRoleMember);
        parametersRegistry.setSlashingPenalty(1, PENALTY);
    }

    function test_unset() public {
        _test_unset(admin);
    }

    function test_unset_RevertWhen_noRole() public {
        bytes32 role = parametersRegistry.DEFAULT_ADMIN_ROLE();
        expectRoleRevert(stranger, role);
        vm.prank(stranger);
        parametersRegistry.unsetSlashingPenalty(1);
    }

    function test_unset_RevertWhen_generalPenaltiesRole() public {
        bytes32 role = parametersRegistry.DEFAULT_ADMIN_ROLE();
        expectRoleRevert(roleMember, role);
        vm.prank(roleMember);
        parametersRegistry.unsetSlashingPenalty(1);
    }

    function test_unset_RevertWhen_curveParametersRole() public {
        bytes32 role = parametersRegistry.DEFAULT_ADMIN_ROLE();
        expectRoleRevert(curveRoleMember, role);
        vm.prank(curveRoleMember);
        parametersRegistry.unsetSlashingPenalty(1);
    }

    function test_get_usualData() public {
        uint256 curveId = 1;

        vm.prank(admin);
        parametersRegistry.setSlashingPenalty(curveId, PENALTY);

        assertEq(parametersRegistry.getSlashingPenalty(curveId), PENALTY);
    }

    function test_get_defaultData() public view {
        assertEq(parametersRegistry.getSlashingPenalty(10), defaultInitData.defaultSlashingPenalty);
    }

    function test_setDefault_maxPenalty() public {
        vm.prank(admin);
        parametersRegistry.setDefaultSlashingPenalty(type(uint128).max);

        assertEq(parametersRegistry.defaultSlashingPenalty(), type(uint128).max);
    }

    function test_set_subEtherPenalty() public {
        // A 2048 ETH validator is penalized by 64 times the per-32-ETH rate.
        uint256 curveId = 1;

        vm.prank(admin);
        parametersRegistry.setSlashingPenalty(curveId, 0.171875 ether);

        assertEq(
            WithdrawnValidatorLib.scalePenalty(
                parametersRegistry.getSlashingPenalty(curveId),
                ValidatorBalanceLimits.MAX_EFFECTIVE_BALANCE
            ),
            11 ether
        );
    }

    function test_setDefault_RevertWhen_Zero() public {
        vm.expectRevert(IParametersRegistry.InvalidSlashingPenalty.selector);
        vm.prank(admin);
        parametersRegistry.setDefaultSlashingPenalty(0);
    }

    function test_setDefault_RevertWhen_PenaltyExceedsMax() public {
        vm.expectRevert(IParametersRegistry.InvalidSlashingPenalty.selector);
        vm.prank(admin);
        parametersRegistry.setDefaultSlashingPenalty(uint256(type(uint128).max) + 1);
    }

    function test_set_RevertWhen_Zero() public {
        vm.expectRevert(IParametersRegistry.InvalidSlashingPenalty.selector);
        vm.prank(admin);
        parametersRegistry.setSlashingPenalty(1, 0);
    }

    function _test_set_default(address from) internal {
        vm.expectEmit(address(parametersRegistry));
        emit IParametersRegistry.DefaultSlashingPenaltySet(PENALTY);
        vm.prank(from);
        parametersRegistry.setDefaultSlashingPenalty(PENALTY);

        assertEq(parametersRegistry.defaultSlashingPenalty(), PENALTY);
    }

    function _test_set(address from) internal {
        uint256 curveId = 1;

        vm.expectEmit(address(parametersRegistry));
        emit IParametersRegistry.SlashingPenaltySet(curveId, PENALTY);
        vm.prank(from);
        parametersRegistry.setSlashingPenalty(curveId, PENALTY);

        assertEq(parametersRegistry.getSlashingPenalty(curveId), PENALTY);
    }

    function _test_unset(address from) internal {
        uint256 curveId = 1;

        vm.prank(from);
        parametersRegistry.setSlashingPenalty(curveId, PENALTY);
        assertEq(parametersRegistry.getSlashingPenalty(curveId), PENALTY);

        vm.expectEmit(address(parametersRegistry));
        emit IParametersRegistry.SlashingPenaltyUnset(curveId);
        vm.prank(from);
        parametersRegistry.unsetSlashingPenalty(curveId);

        assertEq(parametersRegistry.getSlashingPenalty(curveId), defaultInitData.defaultSlashingPenalty);
    }
}

contract ParametersRegistryLivenessThresholdTest is ParametersRegistryBaseTestInitialized, ParametersTest {
    function setUp() public virtual override {
        super.setUp();
        vm.startPrank(admin);
        parametersRegistry.grantRole(parametersRegistry.MANAGE_PERFORMANCE_PARAMETERS_ROLE(), roleMember);
        vm.stopPrank();
    }

    function test_setDefault() public override {
        _test_set_default(roleMember);
    }

    function test_setDefault_FromRoleAdmin() public override {
        _test_set_default(admin);
    }

    function test_setDefault_RevertWhen_noRole() public override {
        uint256 threshold = 3000;

        bytes32 role = parametersRegistry.MANAGE_PERFORMANCE_PARAMETERS_ROLE();
        expectRoleRevert(stranger, role);
        vm.prank(stranger);
        parametersRegistry.setDefaultLivenessThreshold(threshold);
    }

    function test_set() public override {
        _test_set(roleMember);
    }

    function test_set_FromRoleAdmin() public override {
        _test_set(admin);
    }

    function test_set_FromCurveRoleMember() public {
        _test_set(curveRoleMember);
    }

    function test_set_RevertWhen_noRole() public override {
        uint256 curveId = 1;
        uint256 threshold = 3000;

        bytes32 role = parametersRegistry.MANAGE_PERFORMANCE_PARAMETERS_ROLE();
        expectRoleRevert(stranger, role);
        vm.prank(stranger);
        parametersRegistry.setLivenessThreshold(curveId, threshold);
    }

    function test_unset() public override {
        _test_unset(roleMember);
    }

    function test_unset_FromRoleAdmin() public override {
        _test_unset(admin);
    }

    function test_unset_FromCurveRoleMember() public {
        _test_unset(curveRoleMember);
    }

    function test_unset_RevertWhen_noRole() public override {
        uint256 curveId = 1;

        bytes32 role = parametersRegistry.MANAGE_PERFORMANCE_PARAMETERS_ROLE();
        expectRoleRevert(stranger, role);
        vm.prank(stranger);
        parametersRegistry.unsetLivenessThreshold(curveId);
    }

    function test_get_usualData() public override {
        uint256 curveId = 1;
        uint256 expectedThreshold = 3000;

        vm.prank(admin);
        parametersRegistry.setLivenessThreshold(curveId, expectedThreshold);

        uint256 threshold = parametersRegistry.getLivenessThreshold(curveId);

        assertEq(threshold, expectedThreshold);
    }

    function test_get_defaultData() public view override {
        uint256 curveId = 10;
        uint256 threshold = parametersRegistry.getLivenessThreshold(curveId);

        assertEq(threshold, defaultInitData.defaultLivenessThreshold);
    }

    function test_set_zeroOverridesDefault() public {
        uint256 curveId = 1;

        vm.prank(admin);
        parametersRegistry.setLivenessThreshold(curveId, 0);

        assertEq(parametersRegistry.getLivenessThreshold(curveId), 0);
    }

    function test_setDefault_RevertWhen_InvalidThreshold() public {
        vm.expectRevert(IParametersRegistry.InvalidLivenessThreshold.selector);
        vm.prank(admin);
        parametersRegistry.setDefaultLivenessThreshold(10001);
    }

    function test_set_RevertWhen_InvalidThreshold() public {
        vm.expectRevert(IParametersRegistry.InvalidLivenessThreshold.selector);
        vm.prank(admin);
        parametersRegistry.setLivenessThreshold(1, 10001);
    }

    function _test_set_default(address from) internal {
        uint256 threshold = 3000;

        vm.expectEmit(address(parametersRegistry));
        emit IParametersRegistry.DefaultLivenessThresholdSet(threshold);
        vm.prank(from);
        parametersRegistry.setDefaultLivenessThreshold(threshold);

        assertEq(parametersRegistry.defaultLivenessThreshold(), threshold);
    }

    function _test_set(address from) internal {
        uint256 curveId = 1;
        uint256 threshold = 3000;

        vm.expectEmit(address(parametersRegistry));
        emit IParametersRegistry.LivenessThresholdSet(curveId, threshold);
        vm.prank(from);
        parametersRegistry.setLivenessThreshold(curveId, threshold);

        assertEq(parametersRegistry.getLivenessThreshold(curveId), threshold);
    }

    function _test_unset(address from) internal {
        uint256 curveId = 1;
        uint256 expectedThreshold = 3000;

        vm.prank(from);
        parametersRegistry.setLivenessThreshold(curveId, expectedThreshold);

        uint256 threshold = parametersRegistry.getLivenessThreshold(curveId);

        assertEq(threshold, expectedThreshold);

        vm.expectEmit(address(parametersRegistry));
        emit IParametersRegistry.LivenessThresholdUnset(curveId);
        vm.prank(from);
        parametersRegistry.unsetLivenessThreshold(curveId);

        threshold = parametersRegistry.getLivenessThreshold(curveId);

        assertEq(threshold, defaultInitData.defaultLivenessThreshold);
    }
}

contract ParametersRegistryPerformanceCoefficientsTest is ParametersRegistryBaseTestInitialized, ParametersTest {
    function setUp() public virtual override {
        super.setUp();
        vm.startPrank(admin);
        parametersRegistry.grantRole(parametersRegistry.MANAGE_PERFORMANCE_PARAMETERS_ROLE(), roleMember);
        vm.stopPrank();
    }

    function test_setDefault() public override {
        _test_set_default(roleMember);
    }

    function test_setDefault_FromRoleAdmin() public override {
        _test_set_default(admin);
    }

    function test_setDefault_RevertWhen_noRole() public override {
        uint256 attestations = 110;
        uint256 blocks = 25;
        uint256 sync = 10;

        bytes32 role = parametersRegistry.MANAGE_PERFORMANCE_PARAMETERS_ROLE();
        expectRoleRevert(stranger, role);
        vm.prank(stranger);
        parametersRegistry.setDefaultPerformanceCoefficients(attestations, blocks, sync);
    }

    function test_setDefault_RevertWhen_InvalidPerformanceCoefficients() public {
        uint256 attestations = 0;
        uint256 blocks = 0;
        uint256 sync = 0;

        vm.expectRevert(IParametersRegistry.InvalidPerformanceCoefficients.selector);
        vm.prank(admin);
        parametersRegistry.setDefaultPerformanceCoefficients(attestations, blocks, sync);
    }

    function test_set() public override {
        _test_set(roleMember);
    }

    function test_set_FromRoleAdmin() public override {
        _test_set(admin);
    }

    function test_set_FromCurveRoleMember() public {
        _test_set(curveRoleMember);
    }

    function test_set_RevertWhen_noRole() public override {
        uint256 curveId = 1;
        uint256 attestations = 100;
        uint256 blocks = 20;
        uint256 sync = 5;

        bytes32 role = parametersRegistry.MANAGE_PERFORMANCE_PARAMETERS_ROLE();
        expectRoleRevert(stranger, role);
        vm.prank(stranger);
        parametersRegistry.setPerformanceCoefficients(curveId, attestations, blocks, sync);
    }

    function test_set_RevertWhen_InvalidPerformanceCoefficients() public {
        uint256 curveId = 1;
        uint256 attestations = 0;
        uint256 blocks = 0;
        uint256 sync = 0;

        vm.expectRevert(IParametersRegistry.InvalidPerformanceCoefficients.selector);
        vm.prank(admin);
        parametersRegistry.setPerformanceCoefficients(curveId, attestations, blocks, sync);
    }

    function test_unset() public override {
        _test_unset(roleMember);
    }

    function test_unset_FromRoleAdmin() public override {
        _test_unset(admin);
    }

    function test_unset_FromCurveRoleMember() public {
        _test_unset(curveRoleMember);
    }

    function test_unset_RevertWhen_noRole() public override {
        uint256 curveId = 1;

        bytes32 role = parametersRegistry.MANAGE_PERFORMANCE_PARAMETERS_ROLE();
        expectRoleRevert(stranger, role);
        vm.prank(stranger);
        parametersRegistry.unsetPerformanceCoefficients(curveId);
    }

    function test_get_usualData() public override {
        uint256 curveId = 1;
        uint256 attestations = 100;
        uint256 blocks = 20;
        uint256 sync = 5;

        vm.prank(admin);
        parametersRegistry.setPerformanceCoefficients(curveId, attestations, blocks, sync);

        (uint256 attestationsOut, uint256 blocksOut, uint256 syncOut) = parametersRegistry.getPerformanceCoefficients(
            curveId
        );

        assertEq(attestationsOut, attestations);
        assertEq(blocksOut, blocks);
        assertEq(syncOut, sync);
    }

    function test_get_defaultData() public view override {
        uint256 curveId = 10;

        (uint256 attestationsOut, uint256 blocksOut, uint256 syncOut) = parametersRegistry.getPerformanceCoefficients(
            curveId
        );

        assertEq(attestationsOut, defaultInitData.defaultAttestationsWeight);
        assertEq(blocksOut, defaultInitData.defaultBlocksWeight);
        assertEq(syncOut, defaultInitData.defaultSyncWeight);
    }

    function _test_set_default(address from) internal {
        uint256 attestations = 110;
        uint256 blocks = 25;
        uint256 sync = 10;

        vm.expectEmit(address(parametersRegistry));
        emit IParametersRegistry.DefaultPerformanceCoefficientsSet(attestations, blocks, sync);
        vm.prank(from);
        parametersRegistry.setDefaultPerformanceCoefficients(attestations, blocks, sync);

        (uint256 attestationsOut, uint256 blocksOut, uint256 syncOut) = parametersRegistry
            .defaultPerformanceCoefficients();

        assertEq(attestationsOut, attestations);
        assertEq(blocksOut, blocks);
        assertEq(syncOut, sync);
    }

    function _test_set(address from) internal {
        uint256 curveId = 1;
        uint256 attestations = 100;
        uint256 blocks = 20;
        uint256 sync = 5;

        vm.expectEmit(address(parametersRegistry));
        emit IParametersRegistry.PerformanceCoefficientsSet(curveId, attestations, blocks, sync);
        vm.prank(from);
        parametersRegistry.setPerformanceCoefficients(curveId, attestations, blocks, sync);
    }

    function _test_unset(address from) internal {
        uint256 curveId = 1;
        uint256 attestations = 100;
        uint256 blocks = 20;
        uint256 sync = 5;

        vm.prank(from);
        parametersRegistry.setPerformanceCoefficients(curveId, attestations, blocks, sync);

        (uint256 attestationsOut, uint256 blocksOut, uint256 syncOut) = parametersRegistry.getPerformanceCoefficients(
            curveId
        );

        assertEq(attestationsOut, attestations);
        assertEq(blocksOut, blocks);
        assertEq(syncOut, sync);

        vm.prank(from);
        parametersRegistry.unsetPerformanceCoefficients(curveId);

        (attestationsOut, blocksOut, syncOut) = parametersRegistry.getPerformanceCoefficients(curveId);

        assertEq(attestationsOut, defaultInitData.defaultAttestationsWeight);
        assertEq(blocksOut, defaultInitData.defaultBlocksWeight);
        assertEq(syncOut, defaultInitData.defaultSyncWeight);
    }
}

contract ParametersRegistryQueueConfigTest is ParametersRegistryBaseTestInitialized, ParametersTest {
    function setUp() public virtual override {
        super.setUp();
        vm.startPrank(admin);
        parametersRegistry.grantRole(parametersRegistry.MANAGE_QUEUE_CONFIG_ROLE(), roleMember);
        vm.stopPrank();
    }

    function test_setDefault() public override {
        _test_set_default(roleMember);
    }

    function test_setDefault_FromRoleAdmin() public override {
        _test_set_default(admin);
    }

    function test_setDefault_RevertWhen_noRole() public override {
        uint32 priority = 3;
        uint32 maxDeposits = 42;

        bytes32 role = parametersRegistry.MANAGE_QUEUE_CONFIG_ROLE();
        expectRoleRevert(stranger, role);
        vm.prank(stranger);
        parametersRegistry.setDefaultQueueConfig(priority, maxDeposits);
    }

    function test_setDefault_RevertWhen_QueuePriorityAboveLimit() public {
        uint32 priority = uint32(parametersRegistry.QUEUE_LOWEST_PRIORITY()) + 1;
        uint32 maxDeposits = 42;

        vm.expectRevert(IParametersRegistry.QueueCannotBeUsed.selector);
        vm.prank(admin);
        parametersRegistry.setDefaultQueueConfig(priority, maxDeposits);
    }

    function test_setDefault_RevertWhen_ZeroMaxDeposits() public {
        uint32 priority = 1;
        uint32 maxDeposits = 0;

        vm.expectRevert(IParametersRegistry.ZeroMaxDeposits.selector);
        vm.prank(admin);
        parametersRegistry.setDefaultQueueConfig(priority, maxDeposits);
    }

    function test_set() public override {
        _test_set(roleMember);
    }

    function test_set_FromRoleAdmin() public override {
        _test_set(admin);
    }

    function test_set_FromCurveRoleMember() public {
        _test_set(curveRoleMember);
    }

    function test_set_RevertWhen_noRole() public override {
        uint256 curveId = 11;
        uint32 priority = 3;
        uint32 maxDeposits = 42;

        bytes32 role = parametersRegistry.MANAGE_QUEUE_CONFIG_ROLE();
        expectRoleRevert(stranger, role);
        vm.prank(stranger);
        parametersRegistry.setQueueConfig(curveId, priority, maxDeposits);
    }

    function test_unset() public override {
        _test_unset(roleMember);
    }

    function test_unset_FromRoleAdmin() public override {
        _test_unset(admin);
    }

    function test_unset_FromCurveRoleMember() public {
        _test_unset(curveRoleMember);
    }

    function test_unset_RevertWhen_noRole() public override {
        uint256 curveId = 11;
        bytes32 role = parametersRegistry.MANAGE_QUEUE_CONFIG_ROLE();
        expectRoleRevert(stranger, role);
        vm.prank(stranger);
        parametersRegistry.unsetQueueConfig(curveId);
    }

    function test_get_usualData() public override {
        uint256 curveId = 11;
        uint32 priority = 3;
        uint32 maxDeposits = 42;

        vm.expectEmit(address(parametersRegistry));
        emit IParametersRegistry.QueueConfigSet(curveId, priority, maxDeposits);
        vm.prank(admin);
        parametersRegistry.setQueueConfig(curveId, priority, maxDeposits);

        (uint256 priorityOut, uint256 maxDepositsOut) = parametersRegistry.getQueueConfig(curveId);
        assertEq(priorityOut, priority);
        assertEq(maxDepositsOut, maxDeposits);
    }

    function test_get_defaultData() public view override {
        uint256 curveId = 11;

        (uint256 priorityOut, uint256 maxDepositsOut) = parametersRegistry.getQueueConfig(curveId);
        assertEq(priorityOut, defaultInitData.defaultQueuePriority);
        assertEq(maxDepositsOut, defaultInitData.defaultQueueMaxDeposits);
    }

    function test_set_RevertWhen_QueuePriorityAboveLimit() public {
        uint256 curveId = 11;
        uint32 priority = uint32(parametersRegistry.QUEUE_LOWEST_PRIORITY()) + 1;
        uint32 maxDeposits = 42;

        vm.expectRevert(IParametersRegistry.QueueCannotBeUsed.selector);
        vm.prank(admin);
        parametersRegistry.setQueueConfig(curveId, priority, maxDeposits);
    }

    function test_set_RevertWhen_ZeroMaxDeposits() public {
        uint256 curveId = 11;
        uint32 priority = 1;
        uint32 maxDeposits = 0;

        vm.expectRevert(IParametersRegistry.ZeroMaxDeposits.selector);
        vm.prank(admin);
        parametersRegistry.setQueueConfig(curveId, priority, maxDeposits);
    }

    function _test_set_default(address from) internal {
        uint32 priority = 3;
        uint32 maxDeposits = 42;

        vm.expectEmit(address(parametersRegistry));
        emit IParametersRegistry.DefaultQueueConfigSet(priority, maxDeposits);
        vm.prank(from);
        parametersRegistry.setDefaultQueueConfig(priority, maxDeposits);

        (uint256 priorityOut, uint256 maxDepositsOut) = parametersRegistry.defaultQueueConfig();
        assertEq(priorityOut, priority);
        assertEq(maxDepositsOut, maxDeposits);
    }

    function _test_set(address from) internal {
        uint256 curveId = 11;
        uint32 priority = 3;
        uint32 maxDeposits = 42;

        vm.expectEmit(address(parametersRegistry));
        emit IParametersRegistry.QueueConfigSet(curveId, priority, maxDeposits);
        vm.prank(from);
        parametersRegistry.setQueueConfig(curveId, priority, maxDeposits);

        (uint256 priorityOut, uint256 maxDepositsOut) = parametersRegistry.getQueueConfig(curveId);
        assertEq(priorityOut, priority);
        assertEq(maxDepositsOut, maxDeposits);
    }

    function _test_unset(address from) internal {
        uint256 curveId = 11;
        uint32 priority = 3;
        uint32 maxDeposits = 42;

        vm.prank(from);
        parametersRegistry.setQueueConfig(curveId, priority, maxDeposits);

        (uint256 priorityOut, uint256 maxDepositsOut) = parametersRegistry.getQueueConfig(curveId);
        assertEq(priorityOut, priority);
        assertEq(maxDepositsOut, maxDeposits);

        vm.expectEmit(address(parametersRegistry));
        emit IParametersRegistry.QueueConfigUnset(curveId);
        vm.prank(from);
        parametersRegistry.unsetQueueConfig(curveId);

        (priorityOut, maxDepositsOut) = parametersRegistry.getQueueConfig(curveId);
        assertEq(priorityOut, defaultInitData.defaultQueuePriority);
        assertEq(maxDepositsOut, defaultInitData.defaultQueueMaxDeposits);
    }
}

contract ParametersRegistryAllowedExitDelayTest is ParametersRegistryBaseTestInitialized, ParametersTest {
    function setUp() public virtual override {
        super.setUp();
        vm.startPrank(admin);
        parametersRegistry.grantRole(parametersRegistry.MANAGE_VALIDATOR_EXIT_PARAMETERS_ROLE(), roleMember);
        vm.stopPrank();
    }

    function test_setDefault() public override {
        _test_set_default(roleMember);
    }

    function test_setDefault_FromRoleAdmin() public override {
        _test_set_default(admin);
    }

    function test_setDefault_RevertWhen_InvalidAllowedExitDelay() public {
        uint256 delay = 0;

        vm.expectRevert(IParametersRegistry.InvalidAllowedExitDelay.selector);
        vm.prank(admin);
        parametersRegistry.setDefaultAllowedExitDelay(delay);
    }

    function test_setDefault_RevertWhen_noRole() public override {
        uint256 delay = 7 days;

        bytes32 role = parametersRegistry.MANAGE_VALIDATOR_EXIT_PARAMETERS_ROLE();
        expectRoleRevert(stranger, role);
        vm.prank(stranger);
        parametersRegistry.setDefaultAllowedExitDelay(delay);
    }

    function test_set() public override {
        _test_set(roleMember);
    }

    function test_set_FromRoleAdmin() public override {
        _test_set(admin);
    }

    function test_set_FromCurveRoleMember() public {
        _test_set(curveRoleMember);
    }

    function test_set_RevertWhen_InvalidAllowedExitDelay() public {
        uint256 curveId = 1;
        uint256 delay = 0;

        vm.expectRevert(IParametersRegistry.InvalidAllowedExitDelay.selector);
        vm.prank(admin);
        parametersRegistry.setAllowedExitDelay(curveId, delay);
    }

    function test_set_RevertWhen_noRole() public override {
        uint256 curveId = 1;
        uint256 delay = 3 days;

        bytes32 role = parametersRegistry.MANAGE_VALIDATOR_EXIT_PARAMETERS_ROLE();
        expectRoleRevert(stranger, role);
        vm.prank(stranger);
        parametersRegistry.setAllowedExitDelay(curveId, delay);
    }

    function test_unset() public override {
        _test_unset(roleMember);
    }

    function test_unset_FromRoleAdmin() public override {
        _test_unset(admin);
    }

    function test_unset_FromCurveRoleMember() public {
        _test_unset(curveRoleMember);
    }

    function test_unset_RevertWhen_noRole() public override {
        uint256 curveId = 1;

        bytes32 role = parametersRegistry.MANAGE_VALIDATOR_EXIT_PARAMETERS_ROLE();
        expectRoleRevert(stranger, role);
        vm.prank(stranger);
        parametersRegistry.unsetAllowedExitDelay(curveId);
    }

    function test_get_usualData() public override {
        uint256 curveId = 1;
        uint256 delay = 3 days;

        vm.prank(admin);
        parametersRegistry.setAllowedExitDelay(curveId, delay);

        uint256 delayOut = parametersRegistry.getAllowedExitDelay(curveId);

        assertEq(delayOut, delay);
    }

    function test_get_defaultData() public view override {
        uint256 curveId = 10;
        uint256 delayOut = parametersRegistry.getAllowedExitDelay(curveId);

        assertEq(delayOut, defaultInitData.defaultAllowedExitDelay);
    }

    function _test_set_default(address from) internal {
        uint256 delay = 7 days;

        vm.expectEmit(address(parametersRegistry));
        emit IParametersRegistry.DefaultAllowedExitDelaySet(delay);
        vm.prank(from);
        parametersRegistry.setDefaultAllowedExitDelay(delay);

        assertEq(parametersRegistry.defaultAllowedExitDelay(), delay);
    }

    function _test_set(address from) internal {
        uint256 curveId = 1;
        uint256 delay = 3 days;

        vm.expectEmit(address(parametersRegistry));
        emit IParametersRegistry.AllowedExitDelaySet(curveId, delay);
        vm.prank(from);
        parametersRegistry.setAllowedExitDelay(curveId, delay);
    }

    function _test_unset(address from) internal {
        uint256 curveId = 1;
        uint256 delay = 3 days;

        vm.prank(from);
        parametersRegistry.setAllowedExitDelay(curveId, delay);

        uint256 delayOut = parametersRegistry.getAllowedExitDelay(curveId);

        assertEq(delayOut, delay);

        vm.prank(from);
        parametersRegistry.unsetAllowedExitDelay(curveId);

        delayOut = parametersRegistry.getAllowedExitDelay(curveId);

        assertEq(delayOut, defaultInitData.defaultAllowedExitDelay);
    }
}

contract ParametersRegistryExitDelayFeeTest is ParametersRegistryBaseTestInitialized, ParametersTest {
    function setUp() public virtual override {
        super.setUp();
        vm.startPrank(admin);
        parametersRegistry.grantRole(parametersRegistry.MANAGE_VALIDATOR_EXIT_PARAMETERS_ROLE(), roleMember);
        vm.stopPrank();
    }

    function test_setDefault() public override {
        _test_set_default(roleMember);
    }

    function test_setDefault_FromRoleAdmin() public override {
        _test_set_default(admin);
    }

    function test_setDefault_RevertWhen_noRole() public override {
        uint256 penalty = 1 ether;

        bytes32 role = parametersRegistry.MANAGE_VALIDATOR_EXIT_PARAMETERS_ROLE();
        expectRoleRevert(stranger, role);
        vm.prank(stranger);
        parametersRegistry.setDefaultExitDelayFee(penalty);
    }

    function test_set() public override {
        _test_set(roleMember);
    }

    function test_set_FromRoleAdmin() public override {
        _test_set(admin);
    }

    function test_set_FromCurveRoleMember() public {
        _test_set(curveRoleMember);
    }

    function test_set_RevertWhen_noRole() public override {
        uint256 curveId = 1;
        uint256 penalty = 1 ether;

        bytes32 role = parametersRegistry.MANAGE_VALIDATOR_EXIT_PARAMETERS_ROLE();
        expectRoleRevert(stranger, role);
        vm.prank(stranger);
        parametersRegistry.setExitDelayFee(curveId, penalty);
    }

    function test_unset() public override {
        _test_unset(roleMember);
    }

    function test_unset_FromRoleAdmin() public override {
        _test_unset(admin);
    }

    function test_unset_FromCurveRoleMember() public {
        _test_unset(curveRoleMember);
    }

    function test_unset_RevertWhen_noRole() public override {
        uint256 curveId = 1;

        bytes32 role = parametersRegistry.MANAGE_VALIDATOR_EXIT_PARAMETERS_ROLE();
        expectRoleRevert(stranger, role);
        vm.prank(stranger);
        parametersRegistry.unsetExitDelayFee(curveId);
    }

    function test_get_usualData() public override {
        uint256 curveId = 1;
        uint256 penalty = 1 ether;

        vm.prank(admin);
        parametersRegistry.setExitDelayFee(curveId, penalty);

        uint256 penaltyOut = parametersRegistry.getExitDelayFee(curveId);

        assertEq(penaltyOut, penalty);
    }

    function test_get_defaultData() public view override {
        uint256 curveId = 10;
        uint256 penaltyOut = parametersRegistry.getExitDelayFee(curveId);

        assertEq(penaltyOut, defaultInitData.defaultExitDelayFee);
    }

    function _test_set_default(address from) internal {
        uint256 penalty = 1 ether;

        vm.expectEmit(address(parametersRegistry));
        emit IParametersRegistry.DefaultExitDelayFeeSet(penalty);
        vm.prank(from);
        parametersRegistry.setDefaultExitDelayFee(penalty);

        assertEq(parametersRegistry.defaultExitDelayFee(), penalty);
    }

    function _test_set(address from) internal {
        uint256 curveId = 1;
        uint256 penalty = 1 ether;

        vm.expectEmit(address(parametersRegistry));
        emit IParametersRegistry.ExitDelayFeeSet(curveId, penalty);
        vm.prank(from);
        parametersRegistry.setExitDelayFee(curveId, penalty);
    }

    function _test_unset(address from) internal {
        uint256 curveId = 1;
        uint256 penalty = 1 ether;

        vm.prank(from);
        parametersRegistry.setExitDelayFee(curveId, penalty);

        uint256 penaltyOut = parametersRegistry.getExitDelayFee(curveId);

        assertEq(penaltyOut, penalty);

        vm.prank(from);
        parametersRegistry.unsetExitDelayFee(curveId);

        penaltyOut = parametersRegistry.getExitDelayFee(curveId);

        assertEq(penaltyOut, defaultInitData.defaultExitDelayFee);
    }
}

contract ParametersRegistryMaxElWithdrawalRequestFeeTest is ParametersRegistryBaseTestInitialized, ParametersTest {
    function setUp() public virtual override {
        super.setUp();
        vm.startPrank(admin);
        parametersRegistry.grantRole(parametersRegistry.MANAGE_VALIDATOR_EXIT_PARAMETERS_ROLE(), roleMember);
        vm.stopPrank();
    }

    function test_setDefault() public override {
        _test_set_default(roleMember);
    }

    function test_setDefault_FromRoleAdmin() public override {
        _test_set_default(admin);
    }

    function test_setDefault_RevertWhen_noRole() public override {
        uint256 fee = 1 ether;

        bytes32 role = parametersRegistry.MANAGE_VALIDATOR_EXIT_PARAMETERS_ROLE();
        expectRoleRevert(stranger, role);
        vm.prank(stranger);
        parametersRegistry.setDefaultMaxElWithdrawalRequestFee(fee);
    }

    function test_set() public override {
        _test_set(roleMember);
    }

    function test_set_FromRoleAdmin() public override {
        _test_set(admin);
    }

    function test_set_FromCurveRoleMember() public {
        _test_set(curveRoleMember);
    }

    function test_set_RevertWhen_noRole() public override {
        uint256 curveId = 1;
        uint256 fee = 1 ether;

        bytes32 role = parametersRegistry.MANAGE_VALIDATOR_EXIT_PARAMETERS_ROLE();
        expectRoleRevert(stranger, role);
        vm.prank(stranger);
        parametersRegistry.setMaxElWithdrawalRequestFee(curveId, fee);
    }

    function test_unset() public override {
        _test_unset(roleMember);
    }

    function test_unset_FromRoleAdmin() public override {
        _test_unset(admin);
    }

    function test_unset_FromCurveRoleMember() public {
        _test_unset(curveRoleMember);
    }

    function test_unset_RevertWhen_noRole() public override {
        uint256 curveId = 1;

        bytes32 role = parametersRegistry.MANAGE_VALIDATOR_EXIT_PARAMETERS_ROLE();
        expectRoleRevert(stranger, role);
        vm.prank(stranger);
        parametersRegistry.unsetMaxElWithdrawalRequestFee(curveId);
    }

    function test_get_usualData() public override {
        uint256 curveId = 1;
        uint256 fee = 1 ether;

        vm.prank(admin);
        parametersRegistry.setMaxElWithdrawalRequestFee(curveId, fee);

        uint256 feeOut = parametersRegistry.getMaxElWithdrawalRequestFee(curveId);

        assertEq(feeOut, fee);
    }

    function test_get_defaultData() public view override {
        uint256 curveId = 10;
        uint256 feeOut = parametersRegistry.getMaxElWithdrawalRequestFee(curveId);

        assertEq(feeOut, defaultInitData.defaultMaxElWithdrawalRequestFee);
    }

    function _test_set_default(address from) internal {
        uint256 fee = 1 ether;

        vm.expectEmit(address(parametersRegistry));
        emit IParametersRegistry.DefaultMaxElWithdrawalRequestFeeSet(fee);
        vm.prank(from);
        parametersRegistry.setDefaultMaxElWithdrawalRequestFee(fee);
        assertEq(parametersRegistry.defaultMaxElWithdrawalRequestFee(), fee);
    }

    function _test_set(address from) internal {
        uint256 curveId = 1;
        uint256 fee = 1 ether;

        vm.expectEmit(address(parametersRegistry));
        emit IParametersRegistry.MaxElWithdrawalRequestFeeSet(curveId, fee);
        vm.prank(from);
        parametersRegistry.setMaxElWithdrawalRequestFee(curveId, fee);
    }

    function _test_unset(address from) internal {
        uint256 curveId = 1;
        uint256 fee = 1 ether;

        vm.prank(from);
        parametersRegistry.setMaxElWithdrawalRequestFee(curveId, fee);

        uint256 feeOut = parametersRegistry.getMaxElWithdrawalRequestFee(curveId);

        assertEq(feeOut, fee);

        vm.prank(from);
        parametersRegistry.unsetMaxElWithdrawalRequestFee(curveId);

        feeOut = parametersRegistry.getMaxElWithdrawalRequestFee(curveId);

        assertEq(feeOut, defaultInitData.defaultMaxElWithdrawalRequestFee);
    }
}

contract ParametersRegistryCurveParametersTest is ParametersRegistryBaseTestInitialized {
    uint256 constant CURVE_ID = 1;

    function test_getCurveParameters_defaultData() public view {
        IParametersRegistry.CurveParameters memory p = parametersRegistry.getCurveParameters(CURVE_ID);

        assertEq(p.keyRemovalCharge, defaultInitData.defaultKeyRemovalCharge);
        assertEq(p.generalDelayedPenaltyAdditionalFine, defaultInitData.defaultGeneralDelayedPenaltyAdditionalFine);
        assertEq(p.keysLimit, defaultInitData.defaultKeysLimit);
        assertEq(p.queuePriority, defaultInitData.defaultQueuePriority);
        assertEq(p.queueMaxDeposits, defaultInitData.defaultQueueMaxDeposits);

        assertEq(p.rewardShareData.length, 1);
        assertEq(p.rewardShareData[0].minKeyNumber, 1);
        assertEq(p.rewardShareData[0].value, defaultInitData.defaultRewardShare);

        assertEq(p.performanceLeewayData.length, 1);
        assertEq(p.performanceLeewayData[0].minKeyNumber, 1);
        assertEq(p.performanceLeewayData[0].value, defaultInitData.defaultPerformanceLeeway);

        assertEq(p.strikesLifetime, defaultInitData.defaultStrikesLifetime);
        assertEq(p.strikesThreshold, defaultInitData.defaultStrikesThreshold);
        assertEq(p.badPerformancePenalty, defaultInitData.defaultBadPerformancePenalty);
        assertEq(p.attestationsWeight, defaultInitData.defaultAttestationsWeight);
        assertEq(p.blocksWeight, defaultInitData.defaultBlocksWeight);
        assertEq(p.syncWeight, defaultInitData.defaultSyncWeight);
        assertEq(p.allowedExitDelay, defaultInitData.defaultAllowedExitDelay);
        assertEq(p.exitDelayFee, defaultInitData.defaultExitDelayFee);
        assertEq(p.maxElWithdrawalRequestFee, defaultInitData.defaultMaxElWithdrawalRequestFee);
        assertEq(p.slashingPenalty, defaultInitData.defaultSlashingPenalty);
        assertEq(p.livenessThreshold, defaultInitData.defaultLivenessThreshold);

        _assertConsistency(CURVE_ID);
    }

    function test_getCurveParameters_customData() public {
        _setAllCurveParameters();

        IParametersRegistry.CurveParameters memory p = parametersRegistry.getCurveParameters(CURVE_ID);

        assertEq(p.keyRemovalCharge, 1 ether);
        assertEq(p.generalDelayedPenaltyAdditionalFine, 2 ether);
        assertEq(p.keysLimit, 500);
        assertEq(p.queuePriority, 3);
        assertEq(p.queueMaxDeposits, 42);

        assertEq(p.rewardShareData.length, 2);
        assertEq(p.rewardShareData[0].minKeyNumber, 1);
        assertEq(p.rewardShareData[0].value, 10000);
        assertEq(p.rewardShareData[1].minKeyNumber, 10);
        assertEq(p.rewardShareData[1].value, 8000);

        assertEq(p.performanceLeewayData.length, 2);
        assertEq(p.performanceLeewayData[0].minKeyNumber, 1);
        assertEq(p.performanceLeewayData[0].value, 500);
        assertEq(p.performanceLeewayData[1].minKeyNumber, 100);
        assertEq(p.performanceLeewayData[1].value, 400);

        assertEq(p.strikesLifetime, 12);
        assertEq(p.strikesThreshold, 6);
        assertEq(p.badPerformancePenalty, 0.5 ether);
        assertEq(p.attestationsWeight, 100);
        assertEq(p.blocksWeight, 20);
        assertEq(p.syncWeight, 5);
        assertEq(p.allowedExitDelay, 3 days);
        assertEq(p.exitDelayFee, 0.2 ether);
        assertEq(p.maxElWithdrawalRequestFee, 0.3 ether);
        assertEq(p.slashingPenalty, 4 ether);
        assertEq(p.livenessThreshold, 3000);

        _assertConsistency(CURVE_ID);
    }

    function _setAllCurveParameters() internal {
        IParametersRegistry.KeyNumberValueInterval[] memory rsData = new IParametersRegistry.KeyNumberValueInterval[](
            2
        );
        rsData[0] = IParametersRegistry.KeyNumberValueInterval(1, 10000);
        rsData[1] = IParametersRegistry.KeyNumberValueInterval(10, 8000);

        IParametersRegistry.KeyNumberValueInterval[] memory plData = new IParametersRegistry.KeyNumberValueInterval[](
            2
        );
        plData[0] = IParametersRegistry.KeyNumberValueInterval(1, 500);
        plData[1] = IParametersRegistry.KeyNumberValueInterval(100, 400);

        vm.startPrank(admin);
        parametersRegistry.setKeyRemovalCharge(CURVE_ID, 1 ether);
        parametersRegistry.setGeneralDelayedPenaltyAdditionalFine(CURVE_ID, 2 ether);
        parametersRegistry.setKeysLimit(CURVE_ID, 500);
        parametersRegistry.setQueueConfig(CURVE_ID, 3, 42);
        parametersRegistry.setRewardShareData(CURVE_ID, rsData);
        parametersRegistry.setPerformanceLeewayData(CURVE_ID, plData);
        parametersRegistry.setStrikesParams(CURVE_ID, 12, 6);
        parametersRegistry.setBadPerformancePenalty(CURVE_ID, 0.5 ether);
        parametersRegistry.setPerformanceCoefficients(CURVE_ID, 100, 20, 5);
        parametersRegistry.setAllowedExitDelay(CURVE_ID, 3 days);
        parametersRegistry.setExitDelayFee(CURVE_ID, 0.2 ether);
        parametersRegistry.setMaxElWithdrawalRequestFee(CURVE_ID, 0.3 ether);
        parametersRegistry.setSlashingPenalty(CURVE_ID, 4 ether);
        parametersRegistry.setLivenessThreshold(CURVE_ID, 3000);
        vm.stopPrank();
    }

    function _assertConsistency(uint256 curveId) internal view {
        IParametersRegistry.CurveParameters memory p = parametersRegistry.getCurveParameters(curveId);

        assertEq(p.keyRemovalCharge, parametersRegistry.getKeyRemovalCharge(curveId));
        assertEq(
            p.generalDelayedPenaltyAdditionalFine,
            parametersRegistry.getGeneralDelayedPenaltyAdditionalFine(curveId)
        );
        assertEq(p.keysLimit, parametersRegistry.getKeysLimit(curveId));

        (uint32 qp, uint32 md) = parametersRegistry.getQueueConfig(curveId);
        assertEq(p.queuePriority, qp);
        assertEq(p.queueMaxDeposits, md);

        IParametersRegistry.KeyNumberValueInterval[] memory rsOut = parametersRegistry.getRewardShareData(curveId);
        assertEq(p.rewardShareData.length, rsOut.length);
        for (uint256 i = 0; i < rsOut.length; ++i) {
            assertEq(p.rewardShareData[i].minKeyNumber, rsOut[i].minKeyNumber);
            assertEq(p.rewardShareData[i].value, rsOut[i].value);
        }

        IParametersRegistry.KeyNumberValueInterval[] memory plOut = parametersRegistry.getPerformanceLeewayData(
            curveId
        );
        assertEq(p.performanceLeewayData.length, plOut.length);
        for (uint256 i = 0; i < plOut.length; ++i) {
            assertEq(p.performanceLeewayData[i].minKeyNumber, plOut[i].minKeyNumber);
            assertEq(p.performanceLeewayData[i].value, plOut[i].value);
        }

        (uint256 lt, uint256 th) = parametersRegistry.getStrikesParams(curveId);
        assertEq(p.strikesLifetime, lt);
        assertEq(p.strikesThreshold, th);

        assertEq(p.badPerformancePenalty, parametersRegistry.getBadPerformancePenalty(curveId));

        (uint256 aw, uint256 bw, uint256 sw) = parametersRegistry.getPerformanceCoefficients(curveId);
        assertEq(p.attestationsWeight, aw);
        assertEq(p.blocksWeight, bw);
        assertEq(p.syncWeight, sw);

        assertEq(p.allowedExitDelay, parametersRegistry.getAllowedExitDelay(curveId));
        assertEq(p.exitDelayFee, parametersRegistry.getExitDelayFee(curveId));
        assertEq(p.maxElWithdrawalRequestFee, parametersRegistry.getMaxElWithdrawalRequestFee(curveId));
        assertEq(p.slashingPenalty, parametersRegistry.getSlashingPenalty(curveId));
        assertEq(p.livenessThreshold, parametersRegistry.getLivenessThreshold(curveId));
    }
}
