// SPDX-FileCopyrightText: 2026 Lido <info@lido.fi>
// SPDX-License-Identifier: GPL-3.0

pragma solidity 0.8.33;

import { Test, Vm } from "forge-std/Test.sol";

import { Initializable } from "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";
import { IERC165 } from "@openzeppelin/contracts/utils/introspection/IERC165.sol";

import { MetaRegistry } from "src/MetaRegistry.sol";
import { IMetaRegistry, OperatorMetadata } from "src/interfaces/IMetaRegistry.sol";
import { IBondCurve } from "src/interfaces/IBondCurve.sol";
import { NodeOperatorManagementProperties } from "src/interfaces/IBaseModule.sol";
import { ICuratedModule } from "src/interfaces/ICuratedModule.sol";
import { IBaseModule } from "src/interfaces/IBaseModule.sol";
import { IWeightBoostProvider } from "src/interfaces/IWeightBoostProvider.sol";
import { ExternalOperatorLib } from "src/lib/ExternalOperatorLib.sol";

import { CuratedMock } from "../helpers/mocks/CuratedMock.sol";
import { AccountingMock } from "../helpers/mocks/AccountingMock.sol";
import { AdditionalBondRegistryMock } from "../helpers/mocks/AdditionalBondRegistryMock.sol";
import { NodeOperatorsRegistryMock } from "../helpers/mocks/NodeOperatorsRegistryMock.sol";
import { StakingRouterMock } from "../helpers/mocks/StakingRouterMock.sol";
import { Utilities } from "../helpers/Utilities.sol";
import { Fixtures } from "../helpers/Fixtures.sol";

contract MetaRegistryForTest is MetaRegistry {
    constructor(address module) MetaRegistry(module) {}
}

contract WeightBoostProviderMock is IWeightBoostProvider {
    uint256 internal constant DEFAULT_MULTIPLIER_BP = 10_000;

    ICuratedModule public MODULE;
    mapping(uint256 nodeOperatorId => uint256 multiplierBP) public multiplierBP;

    function mock_setMultiplierBP(uint256 nodeOperatorId, uint256 value) external {
        multiplierBP[nodeOperatorId] = value;
    }

    function getInitializedVersion() external pure returns (uint64) {
        return 1;
    }

    function supportsInterface(bytes4 interfaceId) external pure returns (bool) {
        return interfaceId == type(IWeightBoostProvider).interfaceId || interfaceId == type(IERC165).interfaceId;
    }

    function getWeightBoostMultiplierBP(uint256 nodeOperatorId) external view returns (uint256) {
        uint256 value = multiplierBP[nodeOperatorId];
        return value == 0 ? DEFAULT_MULTIPLIER_BP : value;
    }
}

contract MetaRegistryBaseTest is Test, Utilities, Fixtures {
    CuratedMock public module;
    StakingRouterMock public stakingRouter;
    MetaRegistryForTest public registry;
    AdditionalBondRegistryMock public additionalBondRegistry;

    address public admin;
    address public metadataAdmin;
    address public groupManager;
    address public bondCurveWeightManager;
    address public nodeOperatorOwner;
    address public stranger;

    OperatorMetadata internal emptyOperatorMetadata;

    uint8 internal constant MODULE_ID = 1;
    uint8 internal constant EXTERNAL_MODULE_ID = MODULE_ID + 1;
    uint256 internal constant NO_GROUP_ID = 0;
    uint256 internal constant CURVE_WEIGHT = 10000;
    uint16 internal constant MAX_BP = 10000;

    function setUp() public virtual {
        admin = nextAddress("ADMIN");
        metadataAdmin = nextAddress("METADATA_ADMIN");
        groupManager = nextAddress("GROUP_MANAGER");
        bondCurveWeightManager = nextAddress("BOND_CURVE_WEIGHT_MANAGER");
        nodeOperatorOwner = nextAddress("NODE_OPERATOR_OWNER");
        stranger = nextAddress("STRANGER");

        module = new CuratedMock();
        module.mock_setNodeOperatorsCount(3);
        module.mock_setNodeOperatorManagementProperties(
            NodeOperatorManagementProperties({
                managerAddress: nodeOperatorOwner,
                rewardAddress: nodeOperatorOwner,
                extendedManagerPermissions: true
            })
        );
        stakingRouter = StakingRouterMock(module.LIDO_LOCATOR().stakingRouter());
        address[] memory modules = new address[](1);
        modules[0] = address(module);
        stakingRouter.setModules(modules);

        additionalBondRegistry = new AdditionalBondRegistryMock();

        registry = new MetaRegistryForTest(address(module));
        _enableInitializers(address(registry));
        registry.initialize(admin);

        vm.startPrank(admin);
        registry.grantRole(registry.SET_OPERATOR_INFO_ROLE(), metadataAdmin);
        registry.grantRole(registry.MANAGE_OPERATOR_GROUPS_ROLE(), groupManager);
        registry.grantRole(registry.SET_BOND_CURVE_WEIGHT_ROLE(), bondCurveWeightManager);
        vm.stopPrank();
    }
}

contract MetaRegistryGroupsBaseTest is MetaRegistryBaseTest {
    NodeOperatorsRegistryMock public externalModule;

    function setUp() public virtual override {
        super.setUp();

        externalModule = new NodeOperatorsRegistryMock();
        externalModule.mock_setNodeOperatorsCount(2);
        stakingRouter.addModule(EXTERNAL_MODULE_ID, address(externalModule));

        vm.prank(admin);
        registry.setExternalModuleAllowed(EXTERNAL_MODULE_ID, true);
    }

    function _norData(uint8 moduleId_, uint64 nodeOperatorId_) internal pure returns (bytes memory) {
        return abi.encodePacked(uint8(0), moduleId_, nodeOperatorId_);
    }

    function _externalOperator(bytes memory data) internal pure returns (IMetaRegistry.ExternalOperator memory op) {
        op = IMetaRegistry.ExternalOperator({ data: data });
    }

    function _extOperatorsArr0() internal pure returns (IMetaRegistry.ExternalOperator[] memory ops) {}

    function _extOperatorsArr1(bytes memory data) internal pure returns (IMetaRegistry.ExternalOperator[] memory ops) {
        ops = new IMetaRegistry.ExternalOperator[](1);
        ops[0] = _externalOperator(data);
    }

    function _setBondCurveWeight(uint256 curveId, uint256 weight) internal {
        vm.prank(bondCurveWeightManager);
        registry.setBondCurveWeight(curveId, weight);
    }

    /// @dev ID that the next created group will receive.
    function _nextGroupId() internal view returns (uint256) {
        return registry.getOperatorGroupsCount() + 1;
    }

    function _createGroup(
        IMetaRegistry.SubNodeOperator[] memory subNodeOperators,
        IMetaRegistry.ExternalOperator[] memory externalOperators
    ) internal {
        _createGroup("Alpha", subNodeOperators, externalOperators);
    }

    function _createGroup(
        string memory name,
        IMetaRegistry.SubNodeOperator[] memory subNodeOperators,
        IMetaRegistry.ExternalOperator[] memory externalOperators
    ) internal {
        registry.createOrUpdateOperatorGroup(
            NO_GROUP_ID,
            IMetaRegistry.OperatorGroup({
                name: name,
                subNodeOperators: subNodeOperators,
                externalOperators: externalOperators
            })
        );
    }

    function _updateGroup(
        uint256 groupId,
        IMetaRegistry.SubNodeOperator[] memory subNodeOperators,
        IMetaRegistry.ExternalOperator[] memory externalOperators
    ) internal {
        _updateGroup(groupId, "Alpha", subNodeOperators, externalOperators);
    }

    function _clearGroup(uint256 groupId) internal {
        registry.createOrUpdateOperatorGroup(
            groupId,
            IMetaRegistry.OperatorGroup({
                name: "",
                subNodeOperators: _subOperatorsArr0(),
                externalOperators: _extOperatorsArr0()
            })
        );
    }

    function _updateGroup(
        uint256 groupId,
        string memory name,
        IMetaRegistry.SubNodeOperator[] memory subNodeOperators,
        IMetaRegistry.ExternalOperator[] memory externalOperators
    ) internal {
        registry.createOrUpdateOperatorGroup(
            groupId,
            IMetaRegistry.OperatorGroup({
                name: name,
                subNodeOperators: subNodeOperators,
                externalOperators: externalOperators
            })
        );
    }

    function _setExternalNodeOperator(
        uint256 nodeOperatorId,
        uint64 exitedValidators,
        uint64 depositedValidators
    ) internal {
        NodeOperatorsRegistryMock.NodeOperatorData memory data;

        data.totalExitedValidators = exitedValidators;
        data.totalDepositedValidators = depositedValidators;

        externalModule.mock_setNodeOperator(nodeOperatorId, data);
    }

    function _createDefaultGroupWithExternal(
        uint64 subNodeOperatorId,
        uint16 share,
        uint64 externalNodeOperatorId
    ) internal returns (bytes memory externalData) {
        externalData = _norData(EXTERNAL_MODULE_ID, externalNodeOperatorId);
        IMetaRegistry.ExternalOperator[] memory externalOperators = _extOperatorsArr1(externalData);

        vm.prank(groupManager);
        _createGroup(_subOperatorsArr1(subNodeOperatorId, share), externalOperators);
    }

    function _subOperatorsArr0() internal pure returns (IMetaRegistry.SubNodeOperator[] memory ops) {}

    function _subOperatorsArr1(
        uint64 nodeOperatorId,
        uint16 share
    ) internal pure returns (IMetaRegistry.SubNodeOperator[] memory ops) {
        ops = new IMetaRegistry.SubNodeOperator[](1);
        ops[0] = IMetaRegistry.SubNodeOperator({ nodeOperatorId: nodeOperatorId, share: share });
    }

    function _subOperatorsArr2(
        IMetaRegistry.SubNodeOperator memory op0,
        IMetaRegistry.SubNodeOperator memory op1
    ) internal pure returns (IMetaRegistry.SubNodeOperator[] memory ops) {
        ops = new IMetaRegistry.SubNodeOperator[](2);
        ops[0] = op0;
        ops[1] = op1;
    }
}

contract MetaRegistryConstructorTest is MetaRegistryBaseTest {
    function test_constructor_SetsImmutables() public {
        MetaRegistry r = new MetaRegistry(address(module));
        assertEq(address(r.STAKING_ROUTER()), address(stakingRouter));
        assertEq(address(r.MODULE()), address(module));
        assertEq(address(r.ACCOUNTING()), address(module.ACCOUNTING()));
    }

    function test_constructor_RevertWhen_ZeroModule() public {
        vm.expectRevert(IMetaRegistry.ZeroModuleAddress.selector);
        new MetaRegistry(address(0));
    }
}

contract MetaRegistryInitializeTest is MetaRegistryBaseTest {
    function test_getInitializedVersion() public view {
        assertEq(registry.getInitializedVersion(), 1);
    }

    function test_initialize_SetsAdmin() public {
        MetaRegistry r = new MetaRegistry(address(module));
        _enableInitializers(address(r));
        r.initialize(admin);
        assertTrue(r.hasRole(r.DEFAULT_ADMIN_ROLE(), admin));
    }

    function test_initialize_NoGroupsInitially() public {
        MetaRegistry r = new MetaRegistry(address(module));
        _enableInitializers(address(r));
        r.initialize(admin);

        assertEq(r.getOperatorGroupsCount(), 0);
        // NO_GROUP_ID stub is implicitly readable as an empty group.
        IMetaRegistry.OperatorGroup memory groupInfo = r.getOperatorGroup(r.NO_GROUP_ID());
        assertEq(groupInfo.name, "");
        assertEq(groupInfo.subNodeOperators.length, 0);
        assertEq(groupInfo.externalOperators.length, 0);
    }

    function test_initialize_RevertWhen_ZeroAdmin() public {
        MetaRegistry r = new MetaRegistry(address(module));
        _enableInitializers(address(r));
        vm.expectRevert(IMetaRegistry.ZeroAdminAddress.selector);
        r.initialize(address(0));
    }

    function test_initialize_RevertWhen_DoubleCall() public {
        MetaRegistry r = new MetaRegistry(address(module));
        _enableInitializers(address(r));
        r.initialize(admin);
        vm.expectRevert(Initializable.InvalidInitialization.selector);
        r.initialize(admin);
    }
}

contract MetaRegistrySetMetadataAsAdminTest is MetaRegistryBaseTest {
    function test_setOperatorMetadataAsAdmin() public {
        uint256 nodeOperatorId = 0;

        OperatorMetadata memory exp = OperatorMetadata({
            name: "Alpha",
            description: "The first",
            ownerEditsRestricted: false
        });

        vm.prank(metadataAdmin);
        vm.expectEmit(address(registry));
        emit IMetaRegistry.OperatorMetadataSet(nodeOperatorId, exp);
        registry.setOperatorMetadataAsAdmin(nodeOperatorId, exp);

        OperatorMetadata memory got = registry.getOperatorMetadata(nodeOperatorId);
        assertEq(got.name, exp.name);
        assertEq(got.description, exp.description);
        assertEq(got.ownerEditsRestricted, exp.ownerEditsRestricted);
    }

    function test_setMetadataAsAdmin_OverwriteAllowed() public {
        uint256 nodeOperatorId = 0;

        OperatorMetadata memory infoV1 = OperatorMetadata({
            name: "Alpha",
            description: "v1",
            ownerEditsRestricted: false
        });
        OperatorMetadata memory infoV2 = OperatorMetadata({
            name: "Omega",
            description: "v2",
            ownerEditsRestricted: true
        });

        vm.startPrank(metadataAdmin);
        registry.setOperatorMetadataAsAdmin(nodeOperatorId, infoV1);
        registry.setOperatorMetadataAsAdmin(nodeOperatorId, infoV2);
        vm.stopPrank();

        OperatorMetadata memory got = registry.getOperatorMetadata(nodeOperatorId);

        assertEq(got.name, infoV2.name);
        assertEq(got.description, infoV2.description);
        assertEq(got.ownerEditsRestricted, infoV2.ownerEditsRestricted);
    }

    function test_setOperatorMetadataAsAdmin_revertWhen_NameTooLong() public {
        uint256 nodeOperatorId = 0;

        OperatorMetadata memory exp = OperatorMetadata({
            name: string(abi.encodePacked(randomBytes(257))),
            description: "The first",
            ownerEditsRestricted: false
        });

        vm.prank(metadataAdmin);
        vm.expectRevert(IMetaRegistry.OperatorNameTooLong.selector);
        registry.setOperatorMetadataAsAdmin(nodeOperatorId, exp);
    }

    function test_setOperatorMetadataAsAdmin_revertWhen_DescriptionTooLong() public {
        uint256 nodeOperatorId = 0;

        OperatorMetadata memory exp = OperatorMetadata({
            name: "Alpha",
            description: string(abi.encodePacked(randomBytes(1025))),
            ownerEditsRestricted: false
        });

        vm.prank(metadataAdmin);
        vm.expectRevert(IMetaRegistry.OperatorDescriptionTooLong.selector);
        registry.setOperatorMetadataAsAdmin(nodeOperatorId, exp);
    }

    function test_setOperatorMetadataAsAdmin_RevertWhen_NoRole() public {
        uint256 nodeOperatorId = 0;

        expectRoleRevert(stranger, registry.SET_OPERATOR_INFO_ROLE());
        vm.prank(stranger);
        registry.setOperatorMetadataAsAdmin(nodeOperatorId, emptyOperatorMetadata);
    }

    function test_setOperatorMetadataAsAdmin_RevertWhen_NodeOperatorDoesNotExist() public {
        uint256 nonExistentNoId = module.getNodeOperatorsCount();

        vm.prank(metadataAdmin);
        vm.expectRevert(IMetaRegistry.NodeOperatorDoesNotExist.selector);
        registry.setOperatorMetadataAsAdmin(nonExistentNoId, emptyOperatorMetadata);
    }
}

contract MetaRegistrySetMetadataAsOwnerTest is MetaRegistryBaseTest {
    function test_setOperatorMetadataAsOwner() public {
        uint256 nodeOperatorId = 0;

        OperatorMetadata memory exp = OperatorMetadata({
            name: "Alpha",
            description: "The first",
            ownerEditsRestricted: false
        });

        vm.prank(nodeOperatorOwner);
        vm.expectEmit(address(registry));
        emit IMetaRegistry.OperatorMetadataSet(nodeOperatorId, exp);
        registry.setOperatorMetadataAsOwner(nodeOperatorId, exp.name, exp.description);

        OperatorMetadata memory got = registry.getOperatorMetadata(nodeOperatorId);
        assertEq(got.name, exp.name);
        assertEq(got.description, exp.description);
        assertEq(got.ownerEditsRestricted, exp.ownerEditsRestricted);
    }

    function test_setOperatorMetadataAsOwner_RevertWhen_Restricted() public {
        uint256 nodeOperatorId = 0;

        vm.prank(metadataAdmin);
        registry.setOperatorMetadataAsAdmin(
            nodeOperatorId,
            OperatorMetadata({ name: "", description: "", ownerEditsRestricted: true })
        );

        vm.prank(nodeOperatorOwner);
        vm.expectRevert(IMetaRegistry.OwnerEditsRestricted.selector);
        registry.setOperatorMetadataAsOwner(nodeOperatorId, "Name", "Desc");
    }

    function test_setOperatorMetadataAsOwner_RevertWhen_NotOwner() public {
        uint256 nodeOperatorId = 0;

        vm.prank(stranger);
        vm.expectRevert(IMetaRegistry.SenderIsNotEligible.selector);
        registry.setOperatorMetadataAsOwner(nodeOperatorId, "Name", "Desc");
    }

    function test_setOperatorMetadataAsOwner_RevertWhen_NodeOperatorDoesNotExist() public {
        uint256 nonExistentNoId = module.getNodeOperatorsCount();

        vm.prank(nodeOperatorOwner);
        vm.expectRevert(IMetaRegistry.NodeOperatorDoesNotExist.selector);
        registry.setOperatorMetadataAsOwner(nonExistentNoId, "Name", "Desc");
    }

    function test_setOperatorMetadataAsOwner_RevertWhen_NameTooLong() public {
        uint256 nodeOperatorId = 0;

        vm.prank(nodeOperatorOwner);
        vm.expectRevert(IMetaRegistry.OperatorNameTooLong.selector);
        registry.setOperatorMetadataAsOwner(nodeOperatorId, string(abi.encodePacked(randomBytes(257))), "Desc");
    }

    function test_setOperatorMetadataAsOwner_RevertWhen_DescriptionTooLong() public {
        uint256 nodeOperatorId = 0;

        vm.prank(nodeOperatorOwner);
        vm.expectRevert(IMetaRegistry.OperatorDescriptionTooLong.selector);
        registry.setOperatorMetadataAsOwner(nodeOperatorId, "Name", string(abi.encodePacked(randomBytes(1025))));
    }
}

contract MetaRegistryGetMetadataTest is MetaRegistryBaseTest {
    function test_getOperatorMetadata_ReturnsEmptyWhenUnset() public {
        uint256 nodeOperatorId = 0;

        OperatorMetadata memory got = registry.getOperatorMetadata(nodeOperatorId);

        assertEq(got.name, emptyOperatorMetadata.name);
        assertEq(got.description, emptyOperatorMetadata.description);
        assertEq(got.ownerEditsRestricted, emptyOperatorMetadata.ownerEditsRestricted);
    }
}

contract MetaRegistryGroupsCreateTest is MetaRegistryGroupsBaseTest {
    function test_createGroup_CreatesGroup() public {
        IMetaRegistry.SubNodeOperator memory op0 = IMetaRegistry.SubNodeOperator({ nodeOperatorId: 0, share: 6000 });
        IMetaRegistry.SubNodeOperator memory op1 = IMetaRegistry.SubNodeOperator({ nodeOperatorId: 1, share: 4000 });
        bytes memory externalData = _norData(EXTERNAL_MODULE_ID, 0);
        IMetaRegistry.SubNodeOperator[] memory subNodeOperators = _subOperatorsArr2(op0, op1);
        IMetaRegistry.ExternalOperator[] memory externalOperators = _extOperatorsArr1(externalData);

        vm.expectEmit(address(registry));
        uint256 newGroupId = _nextGroupId();
        emit IMetaRegistry.OperatorGroupCreated(
            newGroupId,
            IMetaRegistry.OperatorGroup({
                name: "Alpha",
                subNodeOperators: subNodeOperators,
                externalOperators: externalOperators
            })
        );

        vm.prank(groupManager);
        _createGroup(subNodeOperators, externalOperators);

        assertEq(registry.getOperatorGroupsCount(), newGroupId);
        uint256 groupId0 = registry.getNodeOperatorGroupId(op0.nodeOperatorId);
        assertTrue(groupId0 != NO_GROUP_ID);
        assertEq(groupId0, newGroupId);

        uint256 groupId1 = registry.getNodeOperatorGroupId(op1.nodeOperatorId);
        assertTrue(groupId1 != NO_GROUP_ID);
        assertEq(groupId1, newGroupId);

        uint256 externalGroupId = registry.getExternalOperatorGroupId(_externalOperator(externalData));
        assertTrue(externalGroupId != NO_GROUP_ID);
        assertEq(externalGroupId, newGroupId);

        IMetaRegistry.OperatorGroup memory stored = registry.getOperatorGroup(newGroupId);
        assertEq(stored.subNodeOperators.length, 2);
        assertEq(stored.externalOperators.length, 1);
        assertEq(stored.externalOperators[0].data, externalData);
    }

    function test_createGroup_NoExternalOperators() public {
        uint256 newGroupId = _nextGroupId();

        vm.prank(groupManager);
        _createGroup(_subOperatorsArr1(0, MAX_BP), _extOperatorsArr0());

        IMetaRegistry.OperatorGroup memory stored = registry.getOperatorGroup(newGroupId);
        assertEq(stored.externalOperators.length, 0);
    }

    function test_createGroup_RevertWhen_NotRole() public {
        expectRoleRevert(stranger, registry.MANAGE_OPERATOR_GROUPS_ROLE());
        vm.prank(stranger);
        _createGroup(_subOperatorsArr1(0, MAX_BP), _extOperatorsArr0());
    }

    function test_createGroup_RevertWhen_EmptyGroup() public {
        vm.expectRevert(IMetaRegistry.InvalidOperatorGroup.selector);
        vm.prank(groupManager);
        _createGroup(_subOperatorsArr0(), _extOperatorsArr0());
    }

    function test_createGroup_RevertWhen_ExternalOnlyGroupOnCreate() public {
        vm.expectRevert(IMetaRegistry.InvalidOperatorGroup.selector);
        vm.prank(groupManager);
        _createGroup(_subOperatorsArr0(), _extOperatorsArr1(hex""));
    }

    function test_createGroup_RevertWhen_SharesNotMaxBP() public {
        IMetaRegistry.SubNodeOperator memory op0 = IMetaRegistry.SubNodeOperator({ nodeOperatorId: 0, share: 6000 });
        IMetaRegistry.SubNodeOperator memory op1 = IMetaRegistry.SubNodeOperator({ nodeOperatorId: 1, share: 3000 });

        vm.expectRevert(IMetaRegistry.InvalidSubNodeOperatorShares.selector);
        vm.prank(groupManager);
        _createGroup(_subOperatorsArr2(op0, op1), _extOperatorsArr0());
    }

    function test_createGroup_RevertWhen_SubOperatorDoesNotExist() public {
        uint256 nonExistentNoId = module.getNodeOperatorsCount();

        vm.expectRevert(IMetaRegistry.NodeOperatorDoesNotExist.selector);
        vm.prank(groupManager);
        // forge-lint: disable-next-line(unsafe-typecast)
        _createGroup(_subOperatorsArr1(uint64(nonExistentNoId), MAX_BP), _extOperatorsArr0());
    }

    function test_createGroup_RevertWhen_SubOperatorDuplicatedInGroup() public {
        IMetaRegistry.SubNodeOperator memory op = IMetaRegistry.SubNodeOperator({ nodeOperatorId: 0, share: 5000 });
        vm.expectRevert(abi.encodeWithSelector(IMetaRegistry.NodeOperatorAlreadyInGroup.selector, op.nodeOperatorId));
        vm.prank(groupManager);
        _createGroup(_subOperatorsArr2(op, op), _extOperatorsArr0());
    }

    function test_createGroup_RevertWhen_SubOperatorAlreadyInAnotherGroup() public {
        uint64 nodeOperatorId = 0;

        vm.prank(groupManager);
        _createGroup(_subOperatorsArr1(nodeOperatorId, MAX_BP), _extOperatorsArr0());

        vm.expectRevert(abi.encodeWithSelector(IMetaRegistry.NodeOperatorAlreadyInGroup.selector, nodeOperatorId));
        vm.prank(groupManager);
        _createGroup(_subOperatorsArr1(nodeOperatorId, MAX_BP), _extOperatorsArr0());
    }

    function test_createGroup_RevertWhen_ExternalOperatorDuplicatedInGroup() public {
        externalModule.mock_setNodeOperatorsCount(1);
        IMetaRegistry.ExternalOperator[] memory externalOperators = new IMetaRegistry.ExternalOperator[](2);
        IMetaRegistry.ExternalOperator memory op = _externalOperator(_norData(EXTERNAL_MODULE_ID, 0));

        externalOperators[0] = op;
        externalOperators[1] = op;

        vm.expectRevert(IMetaRegistry.AlreadyUsedAsExternalOperator.selector);
        vm.prank(groupManager);
        _createGroup(_subOperatorsArr1(0, MAX_BP), externalOperators);
    }

    function test_createGroup_RevertWhen_ExternalOperatorAlreadyUsedInAnotherGroup() public {
        externalModule.mock_setNodeOperatorsCount(2);
        uint64 subOp1Id = 0;
        uint64 subOp2Id = 1;

        uint64 extOpId = 0;

        bytes memory extOpData = _createDefaultGroupWithExternal(subOp1Id, MAX_BP, extOpId);

        IMetaRegistry.ExternalOperator[] memory externalOperators = _extOperatorsArr1(extOpData);

        vm.expectRevert(IMetaRegistry.AlreadyUsedAsExternalOperator.selector);
        vm.prank(groupManager);
        _createGroup(_subOperatorsArr1(subOp2Id, MAX_BP), externalOperators);
    }

    function test_createGroup_RevertWhen_ExternalOperatorTypeUnsupported() public {
        IMetaRegistry.ExternalOperator[] memory externalOperators = _extOperatorsArr1(
            abi.encodePacked(uint8(1), EXTERNAL_MODULE_ID, uint64(0))
        );
        vm.expectRevert(ExternalOperatorLib.InvalidExternalOperatorDataEntry.selector);
        vm.prank(groupManager);
        _createGroup(_subOperatorsArr1(0, MAX_BP), externalOperators);
    }

    function test_createGroup_RevertWhen_ExternalModuleNotAllowed() public {
        IMetaRegistry.ExternalOperator[] memory externalOperators = _extOperatorsArr1(
            _norData(uint8(EXTERNAL_MODULE_ID + 1), 0)
        );

        vm.expectRevert(IMetaRegistry.ExternalModuleNotAllowed.selector);
        vm.prank(groupManager);
        _createGroup(_subOperatorsArr1(0, MAX_BP), externalOperators);
    }

    function test_createGroup_RevertWhen_ExternalNodeOperatorDoesNotExist() public {
        uint256 nonExistentNoId = externalModule.getNodeOperatorsCount();
        IMetaRegistry.ExternalOperator[] memory externalOperators = _extOperatorsArr1(
            // forge-lint: disable-next-line(unsafe-typecast)
            _norData(EXTERNAL_MODULE_ID, uint64(nonExistentNoId))
        );

        vm.startPrank(groupManager);
        vm.expectRevert(IMetaRegistry.NodeOperatorDoesNotExist.selector);
        // forge-lint: disable-next-line(unsafe-typecast)
        _createGroup(_subOperatorsArr1(uint64(nonExistentNoId), MAX_BP), externalOperators);
        vm.stopPrank();
    }

    function test_createGroup_CallsNotifyNodeOperatorWeightChange() public {
        _setBondCurveWeight(0, CURVE_WEIGHT);

        IMetaRegistry.SubNodeOperator memory op0 = IMetaRegistry.SubNodeOperator({ nodeOperatorId: 0, share: 6000 });
        IMetaRegistry.SubNodeOperator memory op1 = IMetaRegistry.SubNodeOperator({ nodeOperatorId: 1, share: 4000 });

        vm.expectCall(
            address(module),
            abi.encodeWithSelector(ICuratedModule.notifyNodeOperatorWeightChange.selector, uint256(op0.nodeOperatorId))
        );
        vm.expectCall(
            address(module),
            abi.encodeWithSelector(ICuratedModule.notifyNodeOperatorWeightChange.selector, uint256(op1.nodeOperatorId))
        );
        vm.prank(groupManager);
        _createGroup(_subOperatorsArr2(op0, op1), _extOperatorsArr0());
    }
}

contract MetaRegistryGroupsUpdateTest is MetaRegistryGroupsBaseTest {
    function test_updateGroup_OnlySubOperators() public {
        uint256 newGroupId = _nextGroupId();
        _createDefaultGroupWithExternal(0, MAX_BP, 0);

        IMetaRegistry.SubNodeOperator[] memory subOperators = _subOperatorsArr1(1, MAX_BP);
        IMetaRegistry.ExternalOperator[] memory externalOperators = _extOperatorsArr0();

        vm.expectEmit(address(registry));
        emit IMetaRegistry.OperatorGroupUpdated(
            newGroupId,
            IMetaRegistry.OperatorGroup({
                name: "Alpha",
                subNodeOperators: subOperators,
                externalOperators: externalOperators
            })
        );

        vm.prank(groupManager);
        _updateGroup(newGroupId, subOperators, externalOperators);

        IMetaRegistry.OperatorGroup memory groupInfo = registry.getOperatorGroup(newGroupId);
        assertEq(groupInfo.name, "Alpha");
        assertEq(groupInfo.subNodeOperators.length, 1);
        assertEq(groupInfo.subNodeOperators[0].nodeOperatorId, 1);
        assertEq(groupInfo.subNodeOperators[0].share, MAX_BP);
        assertEq(groupInfo.externalOperators.length, 0);
    }

    function test_updateGroup_OnlyExternalOperators() public {
        externalModule.mock_setNodeOperatorsCount(2);
        uint256 newGroupId = _nextGroupId();

        bytes memory initialExternal = _createDefaultGroupWithExternal(0, MAX_BP, 0);

        bytes memory updatedExternal = _norData(EXTERNAL_MODULE_ID, 1);
        IMetaRegistry.ExternalOperator[] memory externalOperators = _extOperatorsArr1(updatedExternal);

        vm.prank(groupManager);
        _updateGroup(newGroupId, _subOperatorsArr1(0, MAX_BP), externalOperators);

        IMetaRegistry.OperatorGroup memory groupInfo = registry.getOperatorGroup(newGroupId);
        assertEq(groupInfo.externalOperators.length, 1);
        assertEq(groupInfo.externalOperators[0].data, updatedExternal);

        uint256 oldGroupId = registry.getExternalOperatorGroupId(_externalOperator(initialExternal));
        assertEq(oldGroupId, NO_GROUP_ID);

        uint256 groupId = registry.getExternalOperatorGroupId(_externalOperator(updatedExternal));
        assertTrue(groupId != NO_GROUP_ID);
        assertEq(groupId, newGroupId);
    }

    function test_updateGroup_ToEmptyGroup() public {
        uint256 newGroupId = _nextGroupId();

        vm.prank(groupManager);
        _createGroup(_subOperatorsArr1(0, MAX_BP), _extOperatorsArr0());

        vm.expectEmit(address(registry));
        emit IMetaRegistry.OperatorGroupCleared(newGroupId);

        vm.prank(groupManager);
        _clearGroup(newGroupId);

        IMetaRegistry.OperatorGroup memory groupInfo = registry.getOperatorGroup(newGroupId);
        assertEq(groupInfo.subNodeOperators.length, 0);
        assertEq(groupInfo.externalOperators.length, 0);
    }

    function test_updateGroup_RemovesMemberships() public {
        externalModule.mock_setNodeOperatorsCount(1);
        uint256 newGroupId = _nextGroupId();
        bytes memory externalData = _createDefaultGroupWithExternal({
            subNodeOperatorId: 0,
            share: MAX_BP,
            externalNodeOperatorId: 0
        });

        vm.prank(groupManager);
        _clearGroup(newGroupId);

        uint256 groupId = registry.getNodeOperatorGroupId(0);
        assertEq(groupId, NO_GROUP_ID);

        uint256 externalGroupId = registry.getExternalOperatorGroupId(_externalOperator(externalData));
        assertEq(externalGroupId, NO_GROUP_ID);
    }

    function test_updateGroup_ResetsEffectiveWeightForRemovedOperators() public {
        _setBondCurveWeight(0, CURVE_WEIGHT);

        IMetaRegistry.SubNodeOperator memory op0 = IMetaRegistry.SubNodeOperator({ nodeOperatorId: 0, share: 6000 });
        IMetaRegistry.SubNodeOperator memory op1 = IMetaRegistry.SubNodeOperator({ nodeOperatorId: 1, share: 4000 });

        uint256 newGroupId = _nextGroupId();
        vm.prank(groupManager);
        _createGroup(_subOperatorsArr2(op0, op1), _extOperatorsArr0());

        uint256[] memory weightsBefore = registry.getOperatorWeights(UintArr(0, 1));
        assertEq(weightsBefore[0], 6000);
        assertEq(weightsBefore[1], 4000);

        // Update group to only contain operator 1 (removing operator 0).
        vm.prank(groupManager);
        _updateGroup(newGroupId, _subOperatorsArr1(1, MAX_BP), _extOperatorsArr0());

        uint256[] memory weightsAfter = registry.getOperatorWeights(UintArr(0, 1));
        assertEq(weightsAfter[0], 0);
        assertEq(weightsAfter[1], CURVE_WEIGHT); // 10000 * 10000 / 10000

        (uint256 w0, ) = registry.getNodeOperatorWeightAndExternalStake(0);
        assertEq(w0, 0);
    }

    function test_updateGroup_ResetsEffectiveWeightOnEmptyUpdate() public {
        _setBondCurveWeight(0, CURVE_WEIGHT);

        uint256 newGroupId = _nextGroupId();
        vm.prank(groupManager);
        _createGroup(_subOperatorsArr1(0, MAX_BP), _extOperatorsArr0());

        uint256[] memory weightsBefore = registry.getOperatorWeights(UintArr(0));
        assertEq(weightsBefore[0], CURVE_WEIGHT);

        // Update group to empty.
        vm.prank(groupManager);
        _clearGroup(newGroupId);

        uint256[] memory weightsAfter = registry.getOperatorWeights(UintArr(0));
        assertEq(weightsAfter[0], 0);
    }

    function test_updateGroup_RemovedOperatorCanBeReAddedToNewGroup() public {
        _setBondCurveWeight(0, CURVE_WEIGHT);

        uint256 groupId1 = _nextGroupId();
        vm.prank(groupManager);
        _createGroup(_subOperatorsArr1(0, MAX_BP), _extOperatorsArr0());

        // Update group1 to only contain operator 1 (freeing operator 0).
        vm.prank(groupManager);
        _updateGroup(groupId1, _subOperatorsArr1(1, MAX_BP), _extOperatorsArr0());

        // Operator 0 should be free to join a new group.
        uint256 groupId2 = _nextGroupId();
        vm.prank(groupManager);
        _createGroup(_subOperatorsArr1(0, MAX_BP), _extOperatorsArr0());

        uint256 membership = registry.getNodeOperatorGroupId(0);
        assertEq(membership, groupId2);

        uint256[] memory weights = registry.getOperatorWeights(UintArr(0));
        assertEq(weights[0], CURVE_WEIGHT);
    }

    function test_updateGroup_RevertWhen_GroupIdInvalid() public {
        vm.startPrank(groupManager);
        vm.expectRevert(IMetaRegistry.InvalidOperatorGroupId.selector);
        _updateGroup(1, _subOperatorsArr1(0, MAX_BP), _extOperatorsArr0());
        vm.stopPrank();
    }

    function test_updateGroup_RevertWhen_SubOperatorsEmptyButExternalNotEmpty() public {
        externalModule.mock_setNodeOperatorsCount(1);

        IMetaRegistry.ExternalOperator[] memory externalOperators = _extOperatorsArr1(_norData(EXTERNAL_MODULE_ID, 0));
        vm.prank(groupManager);
        _createGroup(_subOperatorsArr1(0, MAX_BP), _extOperatorsArr0());
        uint256 groupId = registry.getOperatorGroupsCount();

        vm.startPrank(groupManager);
        vm.expectRevert(IMetaRegistry.InvalidOperatorGroup.selector);
        _updateGroup(groupId, _subOperatorsArr0(), externalOperators);
        vm.stopPrank();
    }

    function test_updateGroup_RevertWhen_SubOperatorAlreadyInAnotherGroup() public {
        uint256 groupId0 = _nextGroupId();
        vm.prank(groupManager);
        _createGroup(_subOperatorsArr1(0, MAX_BP), _extOperatorsArr0());

        vm.prank(groupManager);
        _createGroup(_subOperatorsArr1(1, MAX_BP), _extOperatorsArr0());

        vm.startPrank(groupManager);
        vm.expectRevert(abi.encodeWithSelector(IMetaRegistry.NodeOperatorAlreadyInGroup.selector, uint256(1)));
        _updateGroup(groupId0, _subOperatorsArr1(1, MAX_BP), _extOperatorsArr0());
        vm.stopPrank();
    }

    function test_updateGroup_CallsNotifyNodeOperatorWeightChange() public {
        _setBondCurveWeight(0, CURVE_WEIGHT);

        uint256 newGroupId = _nextGroupId();
        vm.prank(groupManager);
        _createGroup(_subOperatorsArr1(0, MAX_BP), _extOperatorsArr0());

        // Calls for both removed and added operators.
        vm.expectCall(
            address(module),
            abi.encodeWithSelector(ICuratedModule.notifyNodeOperatorWeightChange.selector, uint256(0))
        );
        vm.expectCall(
            address(module),
            abi.encodeWithSelector(ICuratedModule.notifyNodeOperatorWeightChange.selector, uint256(1))
        );
        vm.prank(groupManager);
        _updateGroup(newGroupId, _subOperatorsArr1(1, MAX_BP), _extOperatorsArr0());
    }

    function test_updateGroup_CallsNotifyNodeOperatorWeightChangeOnEmptyUpdate() public {
        _setBondCurveWeight(0, CURVE_WEIGHT);
        uint256 newGroupId = _nextGroupId();
        vm.prank(groupManager);
        _createGroup(_subOperatorsArr1(0, MAX_BP), _extOperatorsArr0());

        vm.expectCall(
            address(module),
            abi.encodeWithSelector(ICuratedModule.notifyNodeOperatorWeightChange.selector, uint256(0))
        );
        vm.prank(groupManager);
        _clearGroup(newGroupId);
    }
}

contract MetaRegistryGroupsGettersTest is MetaRegistryGroupsBaseTest {
    function test_getOperatorGroup_ReturnsGroup() public {
        IMetaRegistry.SubNodeOperator memory op0 = IMetaRegistry.SubNodeOperator({ nodeOperatorId: 0, share: 7000 });
        IMetaRegistry.SubNodeOperator memory op1 = IMetaRegistry.SubNodeOperator({ nodeOperatorId: 1, share: 3000 });
        IMetaRegistry.SubNodeOperator[] memory subOperators = _subOperatorsArr2(op0, op1);
        bytes memory externalData = _norData(EXTERNAL_MODULE_ID, 0);
        IMetaRegistry.ExternalOperator[] memory externalOperators = _extOperatorsArr1(externalData);
        uint256 newGroupId = _nextGroupId();

        vm.prank(groupManager);
        _createGroup(subOperators, externalOperators);

        IMetaRegistry.OperatorGroup memory stored = registry.getOperatorGroup(newGroupId);
        assertEq(stored.name, "Alpha");
        assertEq(stored.subNodeOperators.length, 2);
        assertEq(stored.subNodeOperators[0].nodeOperatorId, 0);
        assertEq(stored.subNodeOperators[0].share, 7000);
        assertEq(stored.subNodeOperators[1].nodeOperatorId, 1);
        assertEq(stored.subNodeOperators[1].share, 3000);
        assertEq(stored.externalOperators.length, 1);
        assertEq(stored.externalOperators[0].data, externalData);
    }

    function test_getOperatorGroup_RevertWhen_InvalidGroupId() public {
        uint256 invalidGroupId = _nextGroupId();
        vm.expectRevert(IMetaRegistry.InvalidOperatorGroupId.selector);
        registry.getOperatorGroup(invalidGroupId);
    }

    function test_getOperatorGroupsCount_ReturnsCount() public {
        assertEq(registry.getOperatorGroupsCount(), 0);

        vm.prank(groupManager);
        _createGroup(_subOperatorsArr1(0, MAX_BP), _extOperatorsArr0());

        assertEq(registry.getOperatorGroupsCount(), 1);

        vm.prank(groupManager);
        _createGroup(_subOperatorsArr1(1, MAX_BP), _extOperatorsArr0());

        assertEq(registry.getOperatorGroupsCount(), 2);
    }

    function test_getNodeOperatorGroupId_ReturnsFalseWhenDoesNotExist() public {
        uint256 nonExistentGroupId = registry.getOperatorGroupsCount();
        uint256 groupId = registry.getNodeOperatorGroupId(nonExistentGroupId);
        assertEq(groupId, NO_GROUP_ID);
    }

    function test_getExternalOperatorGroupId_ReturnsFalseWhenDoesNotExist() public {
        uint256 nonExistentNoId = externalModule.getNodeOperatorsCount();
        uint256 groupId = registry.getExternalOperatorGroupId(
            // forge-lint: disable-next-line(unsafe-typecast)
            _externalOperator(_norData(EXTERNAL_MODULE_ID, uint64(nonExistentNoId)))
        );
        assertEq(groupId, NO_GROUP_ID);
    }

    function test_membership_ReturnsFalseAfterUpdateToEmpty() public {
        externalModule.mock_setNodeOperatorsCount(1);

        bytes memory externalData = _norData(EXTERNAL_MODULE_ID, 0);
        IMetaRegistry.ExternalOperator[] memory externalOperators = _extOperatorsArr1(externalData);

        vm.prank(groupManager);
        _createGroup(_subOperatorsArr1(0, MAX_BP), externalOperators);

        vm.prank(groupManager);
        _clearGroup(1);

        uint256 groupId = registry.getNodeOperatorGroupId(0);
        assertEq(groupId, NO_GROUP_ID);

        uint256 externalGroupId = registry.getExternalOperatorGroupId(_externalOperator(externalData));
        assertEq(externalGroupId, NO_GROUP_ID);
    }
}

contract MetaRegistryWeightsTest is MetaRegistryGroupsBaseTest {
    function test_getOperatorWeights_ReturnsWeightsInOrder() public {
        _setBondCurveWeight(0, CURVE_WEIGHT);

        IMetaRegistry.SubNodeOperator[] memory subOperators = new IMetaRegistry.SubNodeOperator[](2);
        subOperators[0] = IMetaRegistry.SubNodeOperator({ nodeOperatorId: 0, share: 7000 });
        subOperators[1] = IMetaRegistry.SubNodeOperator({ nodeOperatorId: 1, share: 3000 });

        vm.prank(groupManager);
        _createGroup(subOperators, _extOperatorsArr0());

        uint256[] memory weights = registry.getOperatorWeights(UintArr(0, 1));
        assertEq(weights, UintArr(7000, 3000));
    }

    function test_getOperatorWeights_ReturnsEmptyWhenNoIds() public {
        uint256[] memory weights = registry.getOperatorWeights(UintArr());
        assertEq(weights.length, 0);
    }

    function test_getOperatorWeights_ReturnsZeroWhenNotInGroup() public {
        uint256[] memory weights = registry.getOperatorWeights(UintArr(2));
        assertEq(weights, UintArr(0));
    }

    function test_getNodeOperatorWeight() public {
        _setBondCurveWeight(0, CURVE_WEIGHT);

        IMetaRegistry.SubNodeOperator[] memory subOperators = new IMetaRegistry.SubNodeOperator[](2);
        subOperators[0] = IMetaRegistry.SubNodeOperator({ nodeOperatorId: 0, share: 7000 });
        subOperators[1] = IMetaRegistry.SubNodeOperator({ nodeOperatorId: 1, share: 3000 });

        vm.prank(groupManager);
        _createGroup(subOperators, _extOperatorsArr0());

        uint256 weight = registry.getNodeOperatorWeight(0);
        assertEq(weight, 7000);

        weight = registry.getNodeOperatorWeight(1);
        assertEq(weight, 3000);
    }

    function test_getNodeOperatorWeight_ReturnsZeroWhenNotInGroup() public {
        uint256 weight = registry.getNodeOperatorWeight(2);
        assertEq(weight, 0);
    }

    function test_getNodeOperatorWeightAndExternalStake_ReturnsZeroWhenNotInGroup() public {
        (uint256 weight, uint256 externalStake) = registry.getNodeOperatorWeightAndExternalStake(0);
        assertEq(weight, 0);
        assertEq(externalStake, 0);
    }

    function test_getNodeOperatorWeightAndExternalStake_ReturnsZeroWhenWeightZero() public {
        uint64 noId = 0;
        uint256 bondCurveId = module.ACCOUNTING().getBondCurveId(noId);
        assertEq(registry.getBondCurveWeight(bondCurveId), 0);

        vm.prank(groupManager);
        _createGroup(_subOperatorsArr1(noId, MAX_BP), _extOperatorsArr0());

        (uint256 weight, uint256 externalStake) = registry.getNodeOperatorWeightAndExternalStake(0);
        assertEq(weight, 0);
        assertEq(externalStake, 0);
    }

    function test_getNodeOperatorWeightAndExternalStake_ReturnsWeightNoExternalStake() public {
        _setBondCurveWeight(0, CURVE_WEIGHT);
        IMetaRegistry.SubNodeOperator[] memory subOperators = new IMetaRegistry.SubNodeOperator[](3);
        subOperators[0] = IMetaRegistry.SubNodeOperator({ nodeOperatorId: 0, share: 7000 });
        subOperators[1] = IMetaRegistry.SubNodeOperator({ nodeOperatorId: 1, share: 3000 });
        subOperators[2] = IMetaRegistry.SubNodeOperator({ nodeOperatorId: 2, share: 0 });

        vm.prank(groupManager);
        _createGroup(subOperators, _extOperatorsArr0());

        (uint256 weight0, uint256 externalStake0) = registry.getNodeOperatorWeightAndExternalStake(0);
        assertEq(weight0, 7000);
        assertEq(externalStake0, 0);

        (uint256 weight2, uint256 externalStake2) = registry.getNodeOperatorWeightAndExternalStake(2);
        assertEq(weight2, 0);
        assertEq(externalStake2, 0);
    }

    function test_getNodeOperatorWeightAndExternalStake_DistributesExternalStake() public {
        externalModule.mock_setNodeOperatorsCount(1);
        _setExternalNodeOperator(0, 2, 10);

        _setBondCurveWeight(0, CURVE_WEIGHT);
        IMetaRegistry.SubNodeOperator memory op0 = IMetaRegistry.SubNodeOperator({ nodeOperatorId: 0, share: 5000 });
        IMetaRegistry.SubNodeOperator memory op1 = IMetaRegistry.SubNodeOperator({ nodeOperatorId: 1, share: 5000 });
        IMetaRegistry.SubNodeOperator[] memory subOperators = _subOperatorsArr2(op0, op1);
        IMetaRegistry.ExternalOperator[] memory externalOperators = _extOperatorsArr1(_norData(EXTERNAL_MODULE_ID, 0));

        vm.prank(groupManager);
        _createGroup(subOperators, externalOperators);

        (uint256 weight0, uint256 externalStake0) = registry.getNodeOperatorWeightAndExternalStake(0);
        assertEq(weight0, 5000);
        assertEq(externalStake0, 128 ether);

        (uint256 weight1, uint256 externalStake1) = registry.getNodeOperatorWeightAndExternalStake(1);
        assertEq(weight1, 5000);
        assertEq(externalStake1, 128 ether);
    }

    function test_getNodeOperatorWeightAndExternalStake_SkipsZeroActiveValidators() public {
        externalModule.mock_setNodeOperatorsCount(1);
        _setExternalNodeOperator(0, 10, 10);

        _setBondCurveWeight(0, CURVE_WEIGHT);
        IMetaRegistry.SubNodeOperator[] memory subOperators = _subOperatorsArr1(0, MAX_BP);
        IMetaRegistry.ExternalOperator[] memory externalOperators = _extOperatorsArr1(_norData(EXTERNAL_MODULE_ID, 0));

        vm.prank(groupManager);
        _createGroup(subOperators, externalOperators);

        (uint256 weight, uint256 externalStake) = registry.getNodeOperatorWeightAndExternalStake(0);
        assertEq(weight, CURVE_WEIGHT);
        assertEq(externalStake, 0);
    }
}

contract MetaRegistryWeightBoostProviderTest is MetaRegistryGroupsBaseTest {
    WeightBoostProviderMock public provider;
    WeightBoostProviderMock public secondProvider;

    IMetaRegistry.WeightBoostProviderMode internal constant PER_NODE_OPERATOR_MODE =
        IMetaRegistry.WeightBoostProviderMode.PerNodeOperator;
    IMetaRegistry.WeightBoostProviderMode internal constant MAX_PER_GROUP_MODE =
        IMetaRegistry.WeightBoostProviderMode.MaxPerGroup;

    function setUp() public override {
        super.setUp();

        provider = new WeightBoostProviderMock();
        secondProvider = new WeightBoostProviderMock();
    }

    function _assertWeightBoostProvider(
        uint256 index,
        IWeightBoostProvider expectedProvider,
        IMetaRegistry.WeightBoostProviderMode expectedMode
    ) internal view {
        IMetaRegistry.WeightBoostProviderEntry memory entry = registry.getWeightBoostProviders()[index];
        assertEq(address(entry.provider), address(expectedProvider));
        assertEq(uint256(entry.mode), uint256(expectedMode));
    }

    function test_addWeightBoostProvider_StoresPerNodeOperatorProviderAndLeavesExistingGroupsStale() public {
        _setBondCurveWeight(0, CURVE_WEIGHT);
        uint256 groupId = _nextGroupId();
        vm.prank(groupManager);
        _createGroup(_subOperatorsArr1(0, MAX_BP), _extOperatorsArr0());

        provider.mock_setMultiplierBP(0, 11000);

        vm.expectCall(address(module), abi.encodeWithSelector(IBaseModule.requestFullDepositInfoUpdate.selector));
        vm.expectEmit(address(registry));
        emit IMetaRegistry.WeightBoostProviderAdded(address(provider), PER_NODE_OPERATOR_MODE);
        vm.prank(admin);
        registry.addWeightBoostProvider(address(provider), PER_NODE_OPERATOR_MODE);

        assertEq(registry.getWeightBoostProviders().length, 1);
        _assertWeightBoostProvider(0, provider, PER_NODE_OPERATOR_MODE);
        assertEq(registry.getNodeOperatorWeight(0), CURVE_WEIGHT);

        registry.refreshGroupWeights(groupId);
        assertEq(registry.getNodeOperatorWeight(0), 11000);
    }

    function test_addWeightBoostProvider_StoresMaxPerGroupProviderAndLeavesExistingGroupsStale() public {
        _setBondCurveWeight(0, CURVE_WEIGHT);
        uint256 groupId = _nextGroupId();
        vm.prank(groupManager);
        _createGroup(
            _subOperatorsArr2(
                IMetaRegistry.SubNodeOperator({ nodeOperatorId: 0, share: MAX_BP / 2 }),
                IMetaRegistry.SubNodeOperator({ nodeOperatorId: 1, share: MAX_BP / 2 })
            ),
            _extOperatorsArr0()
        );

        secondProvider.mock_setMultiplierBP(0, 11000);
        secondProvider.mock_setMultiplierBP(1, 12000);

        vm.expectCall(address(module), abi.encodeWithSelector(IBaseModule.requestFullDepositInfoUpdate.selector));
        vm.expectEmit(address(registry));
        emit IMetaRegistry.WeightBoostProviderAdded(address(secondProvider), MAX_PER_GROUP_MODE);
        vm.prank(admin);
        registry.addWeightBoostProvider(address(secondProvider), MAX_PER_GROUP_MODE);

        assertEq(registry.getWeightBoostProviders().length, 1);
        _assertWeightBoostProvider(0, secondProvider, MAX_PER_GROUP_MODE);
        assertEq(registry.getNodeOperatorWeight(0), 5000);
        assertEq(registry.getNodeOperatorWeight(1), 5000);

        registry.refreshGroupWeights(groupId);
        assertEq(registry.getNodeOperatorWeight(0), 6000);
        assertEq(registry.getNodeOperatorWeight(1), 6000);
    }

    function test_addWeightBoostProvider_RevertWhen_InvalidOrDuplicate() public {
        vm.startPrank(admin);

        vm.expectRevert(IMetaRegistry.InvalidWeightBoostProvider.selector);
        registry.addWeightBoostProvider(address(0), PER_NODE_OPERATOR_MODE);

        vm.expectRevert(IMetaRegistry.InvalidWeightBoostProvider.selector);
        registry.addWeightBoostProvider(address(registry), PER_NODE_OPERATOR_MODE);

        registry.addWeightBoostProvider(address(provider), MAX_PER_GROUP_MODE);

        vm.expectRevert(IMetaRegistry.WeightBoostProviderAlreadyAdded.selector);
        registry.addWeightBoostProvider(address(provider), PER_NODE_OPERATOR_MODE);

        vm.stopPrank();
    }

    function test_addWeightBoostProvider_ReAddsRemovedProvider() public {
        _setBondCurveWeight(0, CURVE_WEIGHT);
        provider.mock_setMultiplierBP(0, 11000);
        vm.startPrank(admin);
        registry.addWeightBoostProvider(address(provider), PER_NODE_OPERATOR_MODE);
        registry.removeWeightBoostProvider(address(provider));
        vm.stopPrank();

        uint256 groupId = _nextGroupId();
        vm.prank(groupManager);
        _createGroup(_subOperatorsArr1(0, MAX_BP), _extOperatorsArr0());
        assertEq(registry.getNodeOperatorWeight(0), CURVE_WEIGHT);

        vm.expectCall(address(module), abi.encodeWithSelector(IBaseModule.requestFullDepositInfoUpdate.selector));
        vm.expectEmit(address(registry));
        emit IMetaRegistry.WeightBoostProviderAdded(address(provider), MAX_PER_GROUP_MODE);
        vm.prank(admin);
        registry.addWeightBoostProvider(address(provider), MAX_PER_GROUP_MODE);

        assertEq(registry.getWeightBoostProviders().length, 1);
        _assertWeightBoostProvider(0, provider, MAX_PER_GROUP_MODE);
        assertEq(registry.getNodeOperatorWeight(0), CURVE_WEIGHT);

        registry.refreshGroupWeights(groupId);
        assertEq(registry.getNodeOperatorWeight(0), 11000);
    }

    function test_removeWeightBoostProvider_RemovesProviderAndLeavesExistingGroupsStale() public {
        _setBondCurveWeight(0, CURVE_WEIGHT);
        uint256 groupId = _nextGroupId();
        vm.prank(groupManager);
        _createGroup(_subOperatorsArr1(0, MAX_BP), _extOperatorsArr0());

        provider.mock_setMultiplierBP(0, 11000);
        vm.prank(admin);
        registry.addWeightBoostProvider(address(provider), PER_NODE_OPERATOR_MODE);

        registry.refreshGroupWeights(groupId);
        assertEq(registry.getNodeOperatorWeight(0), 11000);

        vm.expectCall(address(module), abi.encodeWithSelector(IBaseModule.requestFullDepositInfoUpdate.selector));
        vm.expectEmit(address(registry));
        emit IMetaRegistry.WeightBoostProviderRemoved(address(provider));
        vm.prank(admin);
        registry.removeWeightBoostProvider(address(provider));

        assertEq(registry.getWeightBoostProviders().length, 0);
        assertEq(registry.getNodeOperatorWeight(0), 11000);

        registry.refreshGroupWeights(groupId);
        assertEq(registry.getNodeOperatorWeight(0), CURVE_WEIGHT);
    }

    function test_removeWeightBoostProvider_SwapsLastProviderIntoRemovedSlot() public {
        IWeightBoostProvider thirdProvider = new WeightBoostProviderMock();
        vm.startPrank(admin);
        registry.addWeightBoostProvider(address(provider), PER_NODE_OPERATOR_MODE);
        registry.addWeightBoostProvider(address(secondProvider), MAX_PER_GROUP_MODE);
        registry.addWeightBoostProvider(address(thirdProvider), PER_NODE_OPERATOR_MODE);

        registry.removeWeightBoostProvider(address(provider));

        assertEq(registry.getWeightBoostProviders().length, 2);
        _assertWeightBoostProvider(0, thirdProvider, PER_NODE_OPERATOR_MODE);
        _assertWeightBoostProvider(1, secondProvider, MAX_PER_GROUP_MODE);

        registry.removeWeightBoostProvider(address(thirdProvider));
        assertEq(registry.getWeightBoostProviders().length, 1);
        _assertWeightBoostProvider(0, secondProvider, MAX_PER_GROUP_MODE);

        registry.removeWeightBoostProvider(address(secondProvider));
        vm.stopPrank();
        assertEq(registry.getWeightBoostProviders().length, 0);
    }

    function test_removeWeightBoostProvider_FreesSlotAtLimit() public {
        uint256 max = registry.MAX_WEIGHT_BOOST_PROVIDERS();
        vm.startPrank(admin);
        for (uint256 i; i < max; ++i) {
            registry.addWeightBoostProvider(address(new WeightBoostProviderMock()), PER_NODE_OPERATOR_MODE);
        }
        IWeightBoostProvider extra = new WeightBoostProviderMock();
        IWeightBoostProvider removed = registry.getWeightBoostProviders()[2].provider;

        registry.removeWeightBoostProvider(address(removed));
        registry.addWeightBoostProvider(address(extra), MAX_PER_GROUP_MODE);
        vm.stopPrank();

        assertEq(registry.getWeightBoostProviders().length, max);
        _assertWeightBoostProvider(max - 1, extra, MAX_PER_GROUP_MODE);
    }

    function test_refreshGroupWeights_SkipsRemovedProviderInMultiplierLoop() public {
        _setBondCurveWeight(0, CURVE_WEIGHT);
        provider.mock_setMultiplierBP(0, 12000);
        secondProvider.mock_setMultiplierBP(0, 11000);

        vm.startPrank(admin);
        registry.addWeightBoostProvider(address(provider), PER_NODE_OPERATOR_MODE);
        registry.addWeightBoostProvider(address(secondProvider), PER_NODE_OPERATOR_MODE);
        registry.removeWeightBoostProvider(address(provider));
        vm.stopPrank();

        vm.prank(groupManager);
        _createGroup(_subOperatorsArr1(0, MAX_BP), _extOperatorsArr0());

        assertEq(registry.getNodeOperatorWeight(0), 11000);

        registry.refreshOperatorWeight(0);
        assertEq(registry.getNodeOperatorWeight(0), 11000);
    }

    function test_refreshGroupWeights_ClearedGroupWithMaxPerGroupProviderHasZeroWeight() public {
        vm.prank(admin);
        registry.addWeightBoostProvider(address(provider), MAX_PER_GROUP_MODE);

        uint256 groupId = _nextGroupId();
        vm.startPrank(groupManager);
        _createGroup(_subOperatorsArr1(0, MAX_BP), _extOperatorsArr0());
        _clearGroup(groupId);
        vm.stopPrank();

        registry.refreshGroupWeights(groupId);

        assertEq(registry.getNodeOperatorWeight(0), 0);
    }

    function test_refreshGroupWeights_SkipsRemovedMaxPerGroupProvider() public {
        _setBondCurveWeight(0, CURVE_WEIGHT);
        provider.mock_setMultiplierBP(0, 11000);
        provider.mock_setMultiplierBP(1, 12000);

        vm.startPrank(admin);
        registry.addWeightBoostProvider(address(provider), MAX_PER_GROUP_MODE);
        registry.removeWeightBoostProvider(address(provider));
        vm.stopPrank();

        uint256 groupId = _nextGroupId();
        vm.prank(groupManager);
        _createGroup(
            _subOperatorsArr2(
                IMetaRegistry.SubNodeOperator({ nodeOperatorId: 0, share: MAX_BP / 2 }),
                IMetaRegistry.SubNodeOperator({ nodeOperatorId: 1, share: MAX_BP / 2 })
            ),
            _extOperatorsArr0()
        );

        assertEq(registry.getNodeOperatorWeight(0), 5000);
        assertEq(registry.getNodeOperatorWeight(1), 5000);

        vm.prank(admin);
        registry.addWeightBoostProvider(address(provider), MAX_PER_GROUP_MODE);

        registry.refreshGroupWeights(groupId);
        assertEq(registry.getNodeOperatorWeight(0), 6000);
        assertEq(registry.getNodeOperatorWeight(1), 6000);
    }

    function test_createOrUpdateOperatorGroup_ComputesMaxBoundsWithoutOverflow() public {
        uint256 maxProviders = registry.MAX_WEIGHT_BOOST_PROVIDERS();
        uint256 maxWeight = registry.MAX_BOND_CURVE_WEIGHT();
        uint256 tenX = 10 * uint256(MAX_BP);
        vm.prank(bondCurveWeightManager);
        registry.setBondCurveWeight(0, maxWeight);

        vm.startPrank(admin);
        for (uint256 i; i < maxProviders; ++i) {
            WeightBoostProviderMock p = new WeightBoostProviderMock();
            p.mock_setMultiplierBP(0, tenX);
            registry.addWeightBoostProvider(address(p), i % 2 == 0 ? PER_NODE_OPERATOR_MODE : MAX_PER_GROUP_MODE);
        }
        vm.stopPrank();

        vm.prank(groupManager);
        _createGroup(_subOperatorsArr1(0, MAX_BP), _extOperatorsArr0());

        assertEq(registry.getNodeOperatorWeight(0), maxWeight * 10 ** maxProviders);
    }

    function test_removeWeightBoostProvider_RevertWhen_NotFound() public {
        vm.startPrank(admin);
        vm.expectRevert(IMetaRegistry.WeightBoostProviderNotFound.selector);
        registry.removeWeightBoostProvider(address(provider));

        vm.expectRevert(IMetaRegistry.WeightBoostProviderNotFound.selector);
        registry.removeWeightBoostProvider(address(0));

        registry.addWeightBoostProvider(address(provider), PER_NODE_OPERATOR_MODE);
        registry.removeWeightBoostProvider(address(provider));

        vm.expectRevert(IMetaRegistry.WeightBoostProviderNotFound.selector);
        registry.removeWeightBoostProvider(address(provider));
        vm.stopPrank();
    }

    function test_removeWeightBoostProvider_RevertWhen_NoRole() public {
        vm.prank(admin);
        registry.addWeightBoostProvider(address(provider), PER_NODE_OPERATOR_MODE);

        expectRoleRevert(stranger, registry.DEFAULT_ADMIN_ROLE());
        vm.prank(stranger);
        registry.removeWeightBoostProvider(address(provider));
    }

    function test_notifyWeightBoostChanged_FromRemovedProviderIsNoOp() public {
        _setBondCurveWeight(0, CURVE_WEIGHT);
        provider.mock_setMultiplierBP(0, 11000);
        vm.startPrank(admin);
        registry.addWeightBoostProvider(address(provider), PER_NODE_OPERATOR_MODE);
        vm.stopPrank();

        vm.prank(groupManager);
        _createGroup(_subOperatorsArr1(0, MAX_BP), _extOperatorsArr0());
        assertEq(registry.getNodeOperatorWeight(0), 11000);

        vm.prank(admin);
        registry.removeWeightBoostProvider(address(provider));

        vm.prank(address(provider));
        registry.notifyWeightBoostChanged(0);

        assertEq(registry.getNodeOperatorWeight(0), 11000);
    }

    function test_notifyWeightBoostChanged_FromUnknownCallerIsNoOp() public {
        _setBondCurveWeight(0, CURVE_WEIGHT);
        vm.prank(groupManager);
        _createGroup(_subOperatorsArr1(0, MAX_BP), _extOperatorsArr0());

        vm.prank(admin);
        registry.addWeightBoostProvider(address(provider), PER_NODE_OPERATOR_MODE);
        provider.mock_setMultiplierBP(0, 11000);

        vm.prank(stranger);
        registry.notifyWeightBoostChanged(0);

        assertEq(registry.getNodeOperatorWeight(0), CURVE_WEIGHT);
    }

    function test_notifyWeightBoostChanged_NoOpWhenOperatorHasNoGroup() public {
        vm.prank(admin);
        registry.addWeightBoostProvider(address(provider), PER_NODE_OPERATOR_MODE);

        provider.mock_setMultiplierBP(0, 11000);
        vm.prank(address(provider));
        registry.notifyWeightBoostChanged(0);

        assertEq(registry.getNodeOperatorWeight(0), 0);
    }

    function test_notifyWeightBoostProviderConfigChanged_RequestsFullDepositInfoUpdate() public {
        vm.prank(admin);
        registry.addWeightBoostProvider(address(provider), PER_NODE_OPERATOR_MODE);

        vm.expectCall(address(module), abi.encodeWithSelector(IBaseModule.requestFullDepositInfoUpdate.selector));
        vm.expectEmit(address(registry));
        emit IMetaRegistry.WeightBoostProviderConfigChanged(address(provider));
        vm.prank(address(provider));
        registry.notifyWeightBoostProviderConfigChanged();
    }

    function test_notifyWeightBoostProviderConfigChanged_NoOpWhenProviderRemoved() public {
        vm.startPrank(admin);
        registry.addWeightBoostProvider(address(provider), PER_NODE_OPERATOR_MODE);
        registry.removeWeightBoostProvider(address(provider));
        vm.stopPrank();

        vm.mockCallRevert(
            address(module),
            abi.encodeWithSelector(IBaseModule.requestFullDepositInfoUpdate.selector),
            abi.encode("UNEXPECTED_REQUEST_FULL_DEPOSIT_INFO_UPDATE")
        );

        vm.prank(address(provider));
        registry.notifyWeightBoostProviderConfigChanged();
    }

    function test_notifyWeightBoostProviderConfigChanged_NoOpWhenCallerUnknown() public {
        vm.mockCallRevert(
            address(module),
            abi.encodeWithSelector(IBaseModule.requestFullDepositInfoUpdate.selector),
            abi.encode("UNEXPECTED_REQUEST_FULL_DEPOSIT_INFO_UPDATE")
        );

        vm.prank(address(provider));
        registry.notifyWeightBoostProviderConfigChanged();
    }

    function test_addWeightBoostProvider_RevertWhen_MaxProvidersReached() public {
        uint256 max = registry.MAX_WEIGHT_BOOST_PROVIDERS();
        vm.startPrank(admin);
        for (uint256 i; i < max; ++i) {
            registry.addWeightBoostProvider(address(new WeightBoostProviderMock()), PER_NODE_OPERATOR_MODE);
        }
        assertEq(registry.getWeightBoostProviders().length, max);

        IWeightBoostProvider extra = new WeightBoostProviderMock();
        vm.expectRevert(IMetaRegistry.TooManyWeightBoostProviders.selector);
        registry.addWeightBoostProvider(address(extra), PER_NODE_OPERATOR_MODE);
        vm.stopPrank();
    }

    function test_addWeightBoostProvider_RevertWhen_NoRole() public {
        expectRoleRevert(stranger, registry.DEFAULT_ADMIN_ROLE());
        vm.prank(stranger);
        registry.addWeightBoostProvider(address(provider), MAX_PER_GROUP_MODE);
    }

    function test_createAndUpdateGroup_RecalculatesMaxPerGroupFromComposition() public {
        _setBondCurveWeight(0, CURVE_WEIGHT);
        provider.mock_setMultiplierBP(0, 11000);
        provider.mock_setMultiplierBP(1, 12000);

        vm.prank(admin);
        registry.addWeightBoostProvider(address(provider), MAX_PER_GROUP_MODE);

        uint256 groupId = _nextGroupId();
        vm.prank(groupManager);
        _createGroup(
            _subOperatorsArr2(
                IMetaRegistry.SubNodeOperator({ nodeOperatorId: 0, share: MAX_BP / 2 }),
                IMetaRegistry.SubNodeOperator({ nodeOperatorId: 1, share: MAX_BP / 2 })
            ),
            _extOperatorsArr0()
        );
        assertEq(registry.getNodeOperatorWeight(0), 6000);
        assertEq(registry.getNodeOperatorWeight(1), 6000);

        vm.prank(groupManager);
        _updateGroup(groupId, _subOperatorsArr1(0, MAX_BP), _extOperatorsArr0());
        assertEq(registry.getNodeOperatorWeight(0), 11000);
        assertEq(registry.getNodeOperatorWeight(1), 0);

        vm.prank(groupManager);
        _clearGroup(groupId);
        assertEq(registry.getNodeOperatorWeight(0), 0);
    }

    function test_notifyWeightBoostChanged_FromMaxPerGroupProviderRefreshesWholeGroupWhenMaxChanges() public {
        _setBondCurveWeight(0, CURVE_WEIGHT);
        uint256 groupId = _nextGroupId();
        vm.prank(groupManager);
        _createGroup(
            _subOperatorsArr2(
                IMetaRegistry.SubNodeOperator({ nodeOperatorId: 0, share: MAX_BP / 2 }),
                IMetaRegistry.SubNodeOperator({ nodeOperatorId: 1, share: MAX_BP / 2 })
            ),
            _extOperatorsArr0()
        );

        vm.prank(admin);
        registry.addWeightBoostProvider(address(provider), MAX_PER_GROUP_MODE);
        provider.mock_setMultiplierBP(0, 12000);

        vm.expectEmit(address(registry));
        emit IMetaRegistry.GroupWeightsRefreshed(groupId);
        vm.prank(address(provider));
        registry.notifyWeightBoostChanged(0);

        assertEq(registry.getNodeOperatorWeight(0), 6000);
        assertEq(registry.getNodeOperatorWeight(1), 6000);
    }

    function test_notifyWeightBoostChanged_FromMaxPerGroupProviderRefreshesWholeGroupWhenMaxUnchanged() public {
        _setBondCurveWeight(0, CURVE_WEIGHT);
        provider.mock_setMultiplierBP(0, 11000);
        provider.mock_setMultiplierBP(1, 12000);

        vm.prank(admin);
        registry.addWeightBoostProvider(address(provider), MAX_PER_GROUP_MODE);
        uint256 groupId = _nextGroupId();
        vm.prank(groupManager);
        _createGroup(
            _subOperatorsArr2(
                IMetaRegistry.SubNodeOperator({ nodeOperatorId: 0, share: MAX_BP / 2 }),
                IMetaRegistry.SubNodeOperator({ nodeOperatorId: 1, share: MAX_BP / 2 })
            ),
            _extOperatorsArr0()
        );

        provider.mock_setMultiplierBP(0, 11500);

        vm.expectEmit(address(registry));
        emit IMetaRegistry.GroupWeightsRefreshed(groupId);
        vm.prank(address(provider));
        registry.notifyWeightBoostChanged(0);

        assertEq(registry.getNodeOperatorWeight(0), 6000);
        assertEq(registry.getNodeOperatorWeight(1), 6000);
    }

    function test_notifyWeightBoostChanged_FromPerNodeOperatorProviderRefreshesOnlyOperator() public {
        _setBondCurveWeight(0, CURVE_WEIGHT);
        vm.prank(groupManager);
        _createGroup(
            _subOperatorsArr2(
                IMetaRegistry.SubNodeOperator({ nodeOperatorId: 0, share: MAX_BP / 2 }),
                IMetaRegistry.SubNodeOperator({ nodeOperatorId: 1, share: MAX_BP / 2 })
            ),
            _extOperatorsArr0()
        );

        vm.prank(admin);
        registry.addWeightBoostProvider(address(provider), PER_NODE_OPERATOR_MODE);
        provider.mock_setMultiplierBP(0, 11000);

        vm.prank(address(provider));
        registry.notifyWeightBoostChanged(0);

        assertEq(registry.getNodeOperatorWeight(0), 5500);
        assertEq(registry.getNodeOperatorWeight(1), 5000);
    }

    function test_refreshGroupWeights_MultipliesProviderMultipliers() public {
        _setBondCurveWeight(0, CURVE_WEIGHT);
        provider.mock_setMultiplierBP(0, 12000);
        secondProvider.mock_setMultiplierBP(0, 11000);

        vm.startPrank(admin);
        registry.addWeightBoostProvider(address(provider), MAX_PER_GROUP_MODE);
        registry.addWeightBoostProvider(address(secondProvider), PER_NODE_OPERATOR_MODE);
        vm.stopPrank();

        vm.prank(groupManager);
        _createGroup(_subOperatorsArr1(0, MAX_BP), _extOperatorsArr0());

        assertEq(registry.getNodeOperatorWeight(0), 13200);
    }

    function test_refreshGroupWeights_CachesMaxPerGroupProviderMultiplierPerRefresh() public {
        _setBondCurveWeight(0, CURVE_WEIGHT);
        provider.mock_setMultiplierBP(0, 11000);
        provider.mock_setMultiplierBP(1, 12000);
        provider.mock_setMultiplierBP(2, 13000);

        IMetaRegistry.SubNodeOperator[] memory subOperators = new IMetaRegistry.SubNodeOperator[](3);
        subOperators[0] = IMetaRegistry.SubNodeOperator({ nodeOperatorId: 0, share: 3000 });
        subOperators[1] = IMetaRegistry.SubNodeOperator({ nodeOperatorId: 1, share: 3000 });
        subOperators[2] = IMetaRegistry.SubNodeOperator({ nodeOperatorId: 2, share: 4000 });

        uint256 groupId = _nextGroupId();
        vm.prank(groupManager);
        _createGroup(subOperators, _extOperatorsArr0());

        vm.prank(admin);
        registry.addWeightBoostProvider(address(provider), MAX_PER_GROUP_MODE);

        vm.expectCall(
            address(provider),
            abi.encodeCall(IWeightBoostProvider.getWeightBoostMultiplierBP, (uint256(0))),
            1
        );
        vm.expectCall(
            address(provider),
            abi.encodeCall(IWeightBoostProvider.getWeightBoostMultiplierBP, (uint256(1))),
            1
        );
        vm.expectCall(
            address(provider),
            abi.encodeCall(IWeightBoostProvider.getWeightBoostMultiplierBP, (uint256(2))),
            1
        );

        registry.refreshGroupWeights(groupId);

        assertEq(registry.getNodeOperatorWeight(0), 3900);
        assertEq(registry.getNodeOperatorWeight(1), 3900);
        assertEq(registry.getNodeOperatorWeight(2), 5200);
    }

    function test_refreshGroupWeights_UsesSameMultiplierAsOperatorRefresh() public {
        _setBondCurveWeight(0, 10 * CURVE_WEIGHT);
        WeightBoostProviderMock thirdProvider = new WeightBoostProviderMock();

        provider.mock_setMultiplierBP(0, 16293);
        secondProvider.mock_setMultiplierBP(0, 14016);
        thirdProvider.mock_setMultiplierBP(0, 13527);

        vm.startPrank(admin);
        registry.addWeightBoostProvider(address(provider), PER_NODE_OPERATOR_MODE);
        registry.addWeightBoostProvider(address(secondProvider), MAX_PER_GROUP_MODE);
        registry.addWeightBoostProvider(address(thirdProvider), PER_NODE_OPERATOR_MODE);
        vm.stopPrank();

        uint256 groupId = _nextGroupId();
        vm.prank(groupManager);
        _createGroup(_subOperatorsArr1(0, MAX_BP), _extOperatorsArr0());

        assertEq(registry.getNodeOperatorWeight(0), 308906);

        registry.refreshOperatorWeight(0);

        assertEq(registry.getNodeOperatorWeight(0), 308906);
        registry.refreshGroupWeights(groupId);
        assertEq(registry.getNodeOperatorWeight(0), 308906);
    }

    function test_refreshGroupWeights_TakesMaximumPerGroupProvider() public {
        _setBondCurveWeight(0, CURVE_WEIGHT);
        WeightBoostProviderMock thirdProvider = new WeightBoostProviderMock();

        // A and C maxima sit on different operators.
        provider.mock_setMultiplierBP(0, 10333);
        provider.mock_setMultiplierBP(1, 10777);
        thirdProvider.mock_setMultiplierBP(0, 11911);
        thirdProvider.mock_setMultiplierBP(1, 10003);

        vm.startPrank(admin);
        registry.addWeightBoostProvider(address(provider), MAX_PER_GROUP_MODE);
        registry.addWeightBoostProvider(address(thirdProvider), MAX_PER_GROUP_MODE);
        vm.stopPrank();

        uint256 groupId = _nextGroupId();
        vm.prank(groupManager);
        _createGroup(
            _subOperatorsArr2(
                IMetaRegistry.SubNodeOperator({ nodeOperatorId: 0, share: MAX_BP / 2 }),
                IMetaRegistry.SubNodeOperator({ nodeOperatorId: 1, share: MAX_BP / 2 })
            ),
            _extOperatorsArr0()
        );

        registry.refreshGroupWeights(groupId);
        assertEq(registry.getNodeOperatorWeight(0), 6418);
        assertEq(registry.getNodeOperatorWeight(1), 6418);
    }

    function test_refreshWeights_ProviderOrderDoesNotAffectWeight() public {
        _setBondCurveWeight(0, CURVE_WEIGHT);
        WeightBoostProviderMock groupProvider = new WeightBoostProviderMock();
        WeightBoostProviderMock thirdProvider = new WeightBoostProviderMock();

        // Each operator sees the same per-operator raw values in a different provider order.
        provider.mock_setMultiplierBP(0, 16293);
        secondProvider.mock_setMultiplierBP(0, 7500);
        thirdProvider.mock_setMultiplierBP(0, 13527);
        provider.mock_setMultiplierBP(1, 13527);
        secondProvider.mock_setMultiplierBP(1, 16293);
        thirdProvider.mock_setMultiplierBP(1, 7500);
        provider.mock_setMultiplierBP(2, 7500);
        secondProvider.mock_setMultiplierBP(2, 13527);
        thirdProvider.mock_setMultiplierBP(2, 16293);
        for (uint256 i; i < 3; ++i) groupProvider.mock_setMultiplierBP(i, 14016);

        vm.startPrank(admin);
        registry.addWeightBoostProvider(address(provider), PER_NODE_OPERATOR_MODE);
        registry.addWeightBoostProvider(address(secondProvider), PER_NODE_OPERATOR_MODE);
        registry.addWeightBoostProvider(address(groupProvider), MAX_PER_GROUP_MODE);
        registry.addWeightBoostProvider(address(thirdProvider), PER_NODE_OPERATOR_MODE);
        vm.stopPrank();

        uint256 firstGroupId = _nextGroupId();
        for (uint64 i; i < 3; ++i) {
            vm.prank(groupManager);
            _createGroup(_subOperatorsArr1(i, MAX_BP), _extOperatorsArr0());
        }

        for (uint256 i; i < 3; ++i) assertEq(registry.getNodeOperatorWeight(i), 23167);

        for (uint256 i; i < 3; ++i) registry.refreshOperatorWeight(i);
        for (uint256 i; i < 3; ++i) assertEq(registry.getNodeOperatorWeight(i), 23167);

        for (uint256 i; i < 3; ++i) registry.refreshGroupWeights(firstGroupId + i);
        for (uint256 i; i < 3; ++i) assertEq(registry.getNodeOperatorWeight(i), 23167);
    }

    function test_refreshOperatorWeight_AllowsProviderMultiplierBelowBaseline() public {
        _setBondCurveWeight(0, CURVE_WEIGHT);
        vm.prank(groupManager);
        _createGroup(_subOperatorsArr1(0, MAX_BP), _extOperatorsArr0());

        vm.prank(admin);
        registry.addWeightBoostProvider(address(provider), PER_NODE_OPERATOR_MODE);
        provider.mock_setMultiplierBP(0, 9000);

        registry.refreshOperatorWeight(0);

        assertEq(registry.getNodeOperatorWeight(0), 9000);
    }

    function test_refreshGroupWeights_RevertWhen_InvalidGroupId() public {
        vm.expectRevert(IMetaRegistry.InvalidOperatorGroupId.selector);
        registry.refreshGroupWeights(NO_GROUP_ID);

        uint256 nonExistingGroupId = _nextGroupId();
        vm.expectRevert(IMetaRegistry.InvalidOperatorGroupId.selector);
        registry.refreshGroupWeights(nonExistingGroupId);
    }

    function test_refreshOperatorWeight_RecalculatesCurrentProviderValues() public {
        _setBondCurveWeight(0, CURVE_WEIGHT);
        vm.prank(groupManager);
        _createGroup(_subOperatorsArr1(0, MAX_BP), _extOperatorsArr0());

        vm.prank(admin);
        registry.addWeightBoostProvider(address(provider), PER_NODE_OPERATOR_MODE);
        provider.mock_setMultiplierBP(0, 11000);

        registry.refreshOperatorWeight(0);

        assertEq(registry.getNodeOperatorWeight(0), 11000);
    }
}

contract MetaRegistryBondCurveTest is MetaRegistryGroupsBaseTest {
    uint256 internal constant VALID_BOND_CURVE_WEIGHT = CURVE_WEIGHT + 123;

    function test_getBondCurveWeight_ReturnsValue() public {
        assertEq(registry.getBondCurveWeight(0), 0);

        vm.expectCall(address(module), abi.encodeWithSelector(IBaseModule.requestFullDepositInfoUpdate.selector));
        vm.expectEmit(address(registry));
        emit IMetaRegistry.BondCurveWeightSet(0, VALID_BOND_CURVE_WEIGHT);
        vm.prank(bondCurveWeightManager);
        registry.setBondCurveWeight(0, VALID_BOND_CURVE_WEIGHT);

        assertEq(registry.getBondCurveWeight(0), VALID_BOND_CURVE_WEIGHT);
    }

    function test_setBondCurveWeight_AcceptsMaxBondCurveWeight() public {
        uint256 maxWeight = registry.MAX_BOND_CURVE_WEIGHT();
        assertEq(maxWeight, 100 * uint256(MAX_BP));

        vm.prank(bondCurveWeightManager);
        registry.setBondCurveWeight(0, maxWeight);

        assertEq(registry.getBondCurveWeight(0), maxWeight);
    }

    function test_setBondCurveWeight_RevertWhen_NoRole() public {
        expectRoleRevert(stranger, registry.SET_BOND_CURVE_WEIGHT_ROLE());
        vm.prank(stranger);
        registry.setBondCurveWeight(0, VALID_BOND_CURVE_WEIGHT);
    }

    function test_setBondCurveWeight_RevertWhen_InvalidBondCurveId() public {
        uint256 nonExistingCurveId = module.ACCOUNTING().getCurvesCount();
        vm.prank(bondCurveWeightManager);
        vm.expectRevert(IBondCurve.InvalidBondCurveId.selector);
        registry.setBondCurveWeight(nonExistingCurveId, VALID_BOND_CURVE_WEIGHT);
    }

    function test_setBondCurveWeight_RevertWhen_BelowMinNonZeroWeight() public {
        vm.prank(bondCurveWeightManager);
        vm.expectRevert(IMetaRegistry.InvalidBondCurveWeight.selector);
        registry.setBondCurveWeight(0, MAX_BP - 1);
    }

    function test_setBondCurveWeight_RevertWhen_AboveMaxBondCurveWeight() public {
        uint256 maxWeight = registry.MAX_BOND_CURVE_WEIGHT();
        vm.prank(bondCurveWeightManager);
        vm.expectRevert(IMetaRegistry.InvalidBondCurveWeight.selector);
        registry.setBondCurveWeight(0, maxWeight + 1);
    }

    function test_setBondCurveWeight_RevertWhen_SameWeight() public {
        {
            vm.prank(bondCurveWeightManager);
            registry.setBondCurveWeight(0, VALID_BOND_CURVE_WEIGHT);
        }

        vm.prank(bondCurveWeightManager);
        vm.expectRevert(IMetaRegistry.SameBondCurveWeight.selector);
        registry.setBondCurveWeight(0, VALID_BOND_CURVE_WEIGHT);
    }

    function test_refreshOperatorWeight_NoOpWhen_NotInGroup() public {
        expectNoCall(
            address(module),
            abi.encodeWithSelector(ICuratedModule.notifyNodeOperatorWeightChange.selector, uint256(0))
        );
        registry.refreshOperatorWeight(0);

        (uint256 weight, ) = registry.getNodeOperatorWeightAndExternalStake(0);
        assertEq(weight, 0);
    }

    function test_refreshOperatorWeight_EmitsWhen_WeightChanges() public {
        uint64 noId = 0;

        vm.prank(groupManager);
        _createGroup(_subOperatorsArr1(noId, MAX_BP), _extOperatorsArr0());

        // Set bond curve weight so refreshing produces a non-zero effective weight.
        _setBondCurveWeight(0, CURVE_WEIGHT);

        vm.expectEmit(address(registry));
        emit IMetaRegistry.NodeOperatorEffectiveWeightChanged(noId, 0, CURVE_WEIGHT);
        registry.refreshOperatorWeight(noId);

        // Verify effective weight is persisted.
        (uint256 weight, ) = registry.getNodeOperatorWeightAndExternalStake(noId);
        assertEq(weight, CURVE_WEIGHT);
    }

    function test_refreshOperatorWeight_NoEventWhen_WeightUnchanged() public {
        uint64 noId = 0;

        vm.prank(groupManager);
        _createGroup(_subOperatorsArr1(noId, MAX_BP), _extOperatorsArr0());

        // Set bond curve weight and refresh once so the weight is cached.
        _setBondCurveWeight(0, CURVE_WEIGHT);
        registry.refreshOperatorWeight(noId);

        // Refresh again with no underlying change.
        vm.recordLogs();
        registry.refreshOperatorWeight(noId);
        Vm.Log[] memory logs = vm.getRecordedLogs();

        // No NodeOperatorEffectiveWeightChanged event should be emitted.
        for (uint256 i; i < logs.length; ++i) {
            assertTrue(
                logs[i].topics[0] != IMetaRegistry.NodeOperatorEffectiveWeightChanged.selector,
                "unexpected weight change event"
            );
        }
    }

    function test_refreshOperatorWeight_UpdatesGroupEffectiveWeightSum() public {
        IMetaRegistry.SubNodeOperator memory op0 = IMetaRegistry.SubNodeOperator({ nodeOperatorId: 0, share: 6000 });
        IMetaRegistry.SubNodeOperator memory op1 = IMetaRegistry.SubNodeOperator({ nodeOperatorId: 1, share: 4000 });

        vm.prank(groupManager);
        _createGroup(_subOperatorsArr2(op0, op1), _extOperatorsArr0());

        // Both operators use default curve 0.
        _setBondCurveWeight(0, CURVE_WEIGHT);

        // Refresh first operator to cache its effective weight.
        registry.refreshOperatorWeight(0);
        (uint256 w0, ) = registry.getNodeOperatorWeightAndExternalStake(0);
        assertEq(w0, 6000); // 10000 * 6000 / 10000

        // Refresh second operator.
        registry.refreshOperatorWeight(1);
        (uint256 w1, ) = registry.getNodeOperatorWeightAndExternalStake(1);
        assertEq(w1, 4000); // 10000 * 4000 / 10000

        // Change the bond curve weight. This doesn't auto-refresh cached weights.
        _setBondCurveWeight(0, CURVE_WEIGHT * 2);

        // Refresh only operator 0.
        registry.refreshOperatorWeight(0);

        (uint256 w0After, ) = registry.getNodeOperatorWeightAndExternalStake(0);
        assertEq(w0After, 12000); // 20000 * 6000 / 10000

        // Operator 1 still has stale cached weight.
        (uint256 w1After, ) = registry.getNodeOperatorWeightAndExternalStake(1);
        assertEq(w1After, 4000);
    }

    function test_refreshOperatorWeight_AppliesTierWeightMultiplier() public {
        uint64 noId = 0;

        vm.prank(admin);
        registry.addWeightBoostProvider(
            address(additionalBondRegistry),
            IMetaRegistry.WeightBoostProviderMode.PerNodeOperator
        );

        vm.prank(groupManager);
        _createGroup(_subOperatorsArr1(noId, MAX_BP), _extOperatorsArr0());

        _setBondCurveWeight(0, CURVE_WEIGHT);
        additionalBondRegistry.mock_setWeightMultiplier(noId, 5_000);
        registry.refreshOperatorWeight(noId);

        (uint256 weight, ) = registry.getNodeOperatorWeightAndExternalStake(noId);
        assertEq(weight, 15_000); // 10000 * 15000 / 10000
    }

    function test_refreshOperatorWeight_TierWeightMultiplierAppliesToUnroundedShare() public {
        IMetaRegistry.SubNodeOperator memory op0 = IMetaRegistry.SubNodeOperator({ nodeOperatorId: 0, share: 1 });
        IMetaRegistry.SubNodeOperator memory op1 = IMetaRegistry.SubNodeOperator({
            nodeOperatorId: 1,
            share: MAX_BP - 1
        });

        vm.prank(admin);
        registry.addWeightBoostProvider(
            address(additionalBondRegistry),
            IMetaRegistry.WeightBoostProviderMode.PerNodeOperator
        );

        vm.prank(groupManager);
        _createGroup(_subOperatorsArr2(op0, op1), _extOperatorsArr0());

        _setBondCurveWeight(0, CURVE_WEIGHT + 1);
        additionalBondRegistry.mock_setWeightMultiplier(0, 9_999);
        registry.refreshOperatorWeight(0);

        (uint256 weight, ) = registry.getNodeOperatorWeightAndExternalStake(0);
        assertEq(weight, 2); // floor(10001 * 1 * 19999 / MAX_BP^2) = floor(2.0001) = 2
    }
}

contract MetaRegistryExternalModulesTest is MetaRegistryGroupsBaseTest {
    uint8 internal constant ANOTHER_EXTERNAL_MODULE_ID = EXTERNAL_MODULE_ID + 1;

    function test_setExternalModuleAllowed_Allow() public {
        NodeOperatorsRegistryMock anotherModule = new NodeOperatorsRegistryMock();
        stakingRouter.addModule(ANOTHER_EXTERNAL_MODULE_ID, address(anotherModule));

        vm.expectCall(address(module), abi.encodeWithSelector(IBaseModule.requestFullDepositInfoUpdate.selector), 0);
        vm.expectEmit(address(registry));
        emit IMetaRegistry.ExternalModuleSet(ANOTHER_EXTERNAL_MODULE_ID, address(anotherModule));
        vm.prank(admin);
        registry.setExternalModuleAllowed(ANOTHER_EXTERNAL_MODULE_ID, true);

        assertEq(registry.getExternalModuleAddress(ANOTHER_EXTERNAL_MODULE_ID), address(anotherModule));
    }

    function test_setExternalModuleAllowed_Disallow() public {
        vm.expectCall(address(module), abi.encodeWithSelector(IBaseModule.requestFullDepositInfoUpdate.selector), 0);
        vm.expectEmit(address(registry));
        emit IMetaRegistry.ExternalModuleUnset(EXTERNAL_MODULE_ID);
        vm.prank(admin);
        registry.setExternalModuleAllowed(EXTERNAL_MODULE_ID, false);

        assertEq(registry.getExternalModuleAddress(EXTERNAL_MODULE_ID), address(0));
    }

    function test_setExternalModuleAllowed_DisallowZeroesExternalStake() public {
        _setExternalNodeOperator(0, 2, 10);
        _setBondCurveWeight(0, CURVE_WEIGHT);
        _createDefaultGroupWithExternal(0, MAX_BP, 0);

        vm.prank(admin);
        registry.setExternalModuleAllowed(EXTERNAL_MODULE_ID, false);

        (uint256 weight, uint256 externalStake) = registry.getNodeOperatorWeightAndExternalStake(0);
        assertEq(weight, CURVE_WEIGHT);
        assertEq(externalStake, 0);
    }

    function test_setExternalModuleAllowed_ReAllowRestoresExternalStake() public {
        _setExternalNodeOperator(0, 2, 10);
        _setBondCurveWeight(0, CURVE_WEIGHT);
        _createDefaultGroupWithExternal(0, MAX_BP, 0);

        vm.startPrank(admin);
        registry.setExternalModuleAllowed(EXTERNAL_MODULE_ID, false);
        registry.setExternalModuleAllowed(EXTERNAL_MODULE_ID, true);
        vm.stopPrank();

        (, uint256 externalStake) = registry.getNodeOperatorWeightAndExternalStake(0);
        assertEq(externalStake, 256 ether);
    }

    function test_updateGroup_RemovesDisallowedModuleReference() public {
        uint256 groupId = _nextGroupId();
        _createDefaultGroupWithExternal(0, MAX_BP, 0);

        vm.prank(admin);
        registry.setExternalModuleAllowed(EXTERNAL_MODULE_ID, false);

        vm.prank(groupManager);
        _updateGroup(groupId, _subOperatorsArr1(0, MAX_BP), _extOperatorsArr0());

        assertEq(registry.getOperatorGroup(groupId).externalOperators.length, 0);
    }

    function test_setExternalModuleAllowed_RevertWhen_NotAdmin() public {
        expectRoleRevert(stranger, registry.DEFAULT_ADMIN_ROLE());
        vm.prank(stranger);
        registry.setExternalModuleAllowed(EXTERNAL_MODULE_ID, true);
    }

    function test_setExternalModuleAllowed_RevertWhen_ModuleUnregistered() public {
        vm.expectRevert(StakingRouterMock.StakingModuleUnregistered.selector);
        vm.prank(admin);
        registry.setExternalModuleAllowed(ANOTHER_EXTERNAL_MODULE_ID, true);
    }

    function test_setExternalModuleAllowed_RevertWhen_ServedModule() public {
        vm.expectRevert(IMetaRegistry.InvalidExternalModule.selector);
        vm.prank(admin);
        registry.setExternalModuleAllowed(MODULE_ID, true);
    }

    function test_setExternalModuleAllowed_RevertWhen_AlreadyAllowed() public {
        vm.expectRevert(IMetaRegistry.ExternalModuleAlreadySet.selector);
        vm.prank(admin);
        registry.setExternalModuleAllowed(EXTERNAL_MODULE_ID, true);
    }

    function test_setExternalModuleAllowed_RevertWhen_NotAllowed() public {
        vm.expectRevert(IMetaRegistry.ExternalModuleAlreadySet.selector);
        vm.prank(admin);
        registry.setExternalModuleAllowed(ANOTHER_EXTERNAL_MODULE_ID, false);
    }

    function test_updateGroup_RevertWhen_ExternalModuleDisallowed() public {
        uint256 groupId = _nextGroupId();
        bytes memory externalData = _createDefaultGroupWithExternal(0, MAX_BP, 0);

        vm.prank(admin);
        registry.setExternalModuleAllowed(EXTERNAL_MODULE_ID, false);

        vm.expectRevert(IMetaRegistry.ExternalModuleNotAllowed.selector);
        vm.prank(groupManager);
        _updateGroup(groupId, _subOperatorsArr1(0, MAX_BP), _extOperatorsArr1(externalData));
    }
}

contract MetaRegistryTestGroupName is MetaRegistryGroupsBaseTest {
    function test_createGroup_SetsName() public {
        uint256 gid = _nextGroupId();
        vm.prank(groupManager);
        _createGroup("My Group", _subOperatorsArr1(0, MAX_BP), _extOperatorsArr0());
        assertEq(registry.getOperatorGroup(gid).name, "My Group");
    }

    function test_createGroup_RevertWhen_NameTooLong() public {
        vm.expectRevert(IMetaRegistry.InvalidOperatorGroupName.selector);
        vm.prank(groupManager);
        _createGroup(string(abi.encodePacked(randomBytes(257))), _subOperatorsArr1(0, MAX_BP), _extOperatorsArr0());
    }

    function test_updateGroup_UpdatesName() public {
        uint256 gid = _nextGroupId();
        vm.prank(groupManager);
        _createGroup("First", _subOperatorsArr1(0, MAX_BP), _extOperatorsArr0());

        vm.prank(groupManager);
        _updateGroup(gid, "Second", _subOperatorsArr1(0, MAX_BP), _extOperatorsArr0());

        assertEq(registry.getOperatorGroup(gid).name, "Second");
    }

    function test_updateGroup_UpdatesName_EmitsEvent() public {
        uint256 gid = _nextGroupId();
        IMetaRegistry.SubNodeOperator[] memory subs = _subOperatorsArr1(0, MAX_BP);

        vm.prank(groupManager);
        _createGroup("Foo", subs, _extOperatorsArr0());

        vm.expectEmit(address(registry));
        emit IMetaRegistry.OperatorGroupUpdated(
            gid,
            IMetaRegistry.OperatorGroup({ name: "Bar", subNodeOperators: subs, externalOperators: _extOperatorsArr0() })
        );
        vm.prank(groupManager);
        _updateGroup(gid, "Bar", subs, _extOperatorsArr0());
    }

    function test_updateGroup_SameName_Allowed() public {
        uint256 gid = _nextGroupId();
        vm.prank(groupManager);
        _createGroup("Same", _subOperatorsArr1(0, MAX_BP), _extOperatorsArr0());

        vm.prank(groupManager);
        _updateGroup(gid, "Same", _subOperatorsArr1(0, MAX_BP), _extOperatorsArr0());

        assertEq(registry.getOperatorGroup(gid).name, "Same");
    }

    function test_updateGroup_RevertWhen_NameTooLong() public {
        uint256 gid = _nextGroupId();
        vm.prank(groupManager);
        _createGroup("Valid", _subOperatorsArr1(0, MAX_BP), _extOperatorsArr0());

        vm.expectRevert(IMetaRegistry.InvalidOperatorGroupName.selector);
        vm.prank(groupManager);
        _updateGroup(
            gid,
            string(abi.encodePacked(randomBytes(257))),
            _subOperatorsArr1(0, MAX_BP),
            _extOperatorsArr0()
        );
    }

    function test_createGroup_EmptyName_Allowed() public {
        uint256 gid = _nextGroupId();
        vm.prank(groupManager);
        _createGroup("", _subOperatorsArr1(0, MAX_BP), _extOperatorsArr0());
        assertEq(registry.getOperatorGroup(gid).name, "");
    }

    function test_createGroup_NameAtMaxLength_Succeeds() public {
        uint256 gid = _nextGroupId();
        string memory maxName = string(abi.encodePacked(randomBytes(256)));
        vm.prank(groupManager);
        _createGroup(maxName, _subOperatorsArr1(0, MAX_BP), _extOperatorsArr0());
        assertEq(bytes(registry.getOperatorGroup(gid).name).length, 256);
    }

    function test_updateGroup_NameToEmpty_Allowed() public {
        uint256 gid = _nextGroupId();
        vm.prank(groupManager);
        _createGroup("HasName", _subOperatorsArr1(0, MAX_BP), _extOperatorsArr0());

        vm.prank(groupManager);
        _updateGroup(gid, "", _subOperatorsArr1(0, MAX_BP), _extOperatorsArr0());

        assertEq(registry.getOperatorGroup(gid).name, "");
    }

    function test_updateGroup_ClearPath_NameIsCleared() public {
        uint256 gid = _nextGroupId();
        vm.prank(groupManager);
        _createGroup("Valid", _subOperatorsArr1(0, MAX_BP), _extOperatorsArr0());

        vm.prank(groupManager);
        _clearGroup(gid);

        IMetaRegistry.OperatorGroup memory groupInfo = registry.getOperatorGroup(gid);
        assertEq(groupInfo.name, "");
        assertEq(groupInfo.subNodeOperators.length, 0);
    }

    function test_updateGroup_ReactivateAfterClear() public {
        uint256 gid = _nextGroupId();
        vm.prank(groupManager);
        _createGroup("First", _subOperatorsArr1(0, MAX_BP), _extOperatorsArr0());

        vm.prank(groupManager);
        _clearGroup(gid);

        vm.prank(groupManager);
        _updateGroup(gid, "Second", _subOperatorsArr1(0, MAX_BP), _extOperatorsArr0());

        IMetaRegistry.OperatorGroup memory groupInfo = registry.getOperatorGroup(gid);
        assertEq(groupInfo.name, "Second");
        assertEq(groupInfo.subNodeOperators.length, 1);
    }

    function test_updateGroup_ClearPath_RevertWhen_NameNotEmpty() public {
        uint256 gid = _nextGroupId();
        vm.prank(groupManager);
        _createGroup("Valid", _subOperatorsArr1(0, MAX_BP), _extOperatorsArr0());

        vm.expectRevert(IMetaRegistry.InvalidOperatorGroup.selector);
        vm.prank(groupManager);
        _updateGroup(gid, "NotEmpty", _subOperatorsArr0(), _extOperatorsArr0());
    }
}
