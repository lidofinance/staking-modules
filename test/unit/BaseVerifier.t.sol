// SPDX-FileCopyrightText: 2026 Lido <info@lido.fi>
// SPDX-License-Identifier: GPL-3.0
pragma solidity 0.8.33;

import { Test } from "forge-std/Test.sol";

import { PausableUntil } from "src/lib/utils/PausableUntil.sol";
import { BaseVerifier } from "src/abstract/BaseVerifier.sol";
import { GIndex } from "src/lib/GIndex.sol";
import { GIndices } from "src/lib/GIndices.sol";
import { BeaconBlockHeader, FAR_FUTURE_EPOCH, Slot } from "src/lib/Types.sol";
import { SSZ } from "src/lib/SSZ.sol";
import { WCType, toWC } from "script/utils/WithdrawalCredentials.sol";

import { IBaseVerifier } from "src/interfaces/IBaseVerifier.sol";
import { IBaseModule } from "src/interfaces/IBaseModule.sol";

import { BeaconProofs } from "test/helpers/BeaconProofs.sol";
import { Utilities } from "test/helpers/Utilities.sol";
import { Stub } from "test/helpers/mocks/Stub.sol";

function dec(Slot self) pure returns (Slot slot) {
    assembly ("memory-safe") {
        slot := sub(self, 1)
    }
}

function inc(Slot self) pure returns (Slot slot) {
    assembly ("memory-safe") {
        slot := add(self, 1)
    }
}

function add(Slot self, uint64 v) pure returns (Slot slot) {
    assembly ("memory-safe") {
        slot := add(self, v)
    }
}

using { dec, inc, add } for Slot;

/// @dev The suites below cover `BaseVerifier` and run against every module verifier. A verifier suite inherits a
///      suite and a deployer of the verifier. What a verifier reports to its module is tested by the verifier suite.
abstract contract BaseVerifierTestBase is Test, Utilities {
    BaseVerifier internal verifier;
    Stub internal module;
    address internal admin;
    address internal stranger;

    function _newVerifier(
        bytes32 withdrawalCredentials,
        address moduleAddress,
        uint64 slotsPerEpoch,
        uint64 secondsPerSlot,
        Slot firstSupportedSlot,
        Slot gloasSlot,
        Slot capellaSlot,
        address adminAddress
    ) internal virtual returns (BaseVerifier);

    function _setUpActors() internal {
        module = new Stub();
        admin = nextAddress("ADMIN");
        stranger = nextAddress("STRANGER");
    }

    function _deployVerifier(bytes32 withdrawalCredentials, Slot firstSupportedSlot, Slot gloasSlot) internal {
        verifier = _newVerifier({
            withdrawalCredentials: withdrawalCredentials,
            moduleAddress: address(module),
            slotsPerEpoch: 32,
            secondsPerSlot: 12,
            firstSupportedSlot: firstSupportedSlot,
            gloasSlot: gloasSlot,
            capellaSlot: Slot.wrap(0),
            adminAddress: admin
        });

        vm.startPrank(admin);
        verifier.grantRole(verifier.PAUSE_ROLE(), admin);
        verifier.grantRole(verifier.RESUME_ROLE(), admin);
        vm.stopPrank();
    }

    function _pause() internal {
        vm.prank(admin);
        verifier.pauseFor(1 days);
    }
}

abstract contract BaseVerifierConstructorTest is BaseVerifierTestBase {
    Slot internal constant FIRST_SLOT = Slot.wrap(100_500);

    function setUp() public {
        _setUpActors();
    }

    function test_constructor_HappyPath() public {
        address withdrawalAddress = nextAddress("WITHDRAWAL_ADDRESS");
        bytes32 withdrawalCredentials = toWC(withdrawalAddress, WCType.Compounding);

        verifier = _newVerifier({
            withdrawalCredentials: withdrawalCredentials,
            moduleAddress: address(module),
            slotsPerEpoch: 32,
            secondsPerSlot: 12,
            firstSupportedSlot: FIRST_SLOT,
            gloasSlot: FIRST_SLOT.inc(),
            capellaSlot: Slot.wrap(8192),
            adminAddress: admin
        });

        assertEq(verifier.WITHDRAWAL_CREDENTIALS(), withdrawalCredentials);
        assertEq(verifier.WITHDRAWAL_ADDRESS(), withdrawalAddress);
        assertEq(address(verifier.MODULE()), address(module));
        assertEq(verifier.SLOTS_PER_EPOCH(), 32);
        assertEq(verifier.SECONDS_PER_SLOT(), 12);
        assertEq(verifier.SLOTS_PER_HISTORICAL_ROOT(), 8192);
        _assertEq(verifier.GI_WITHDRAWALS_PRE_GLOAS(), GIndices.WITHDRAWALS_ELECTRA);
        _assertEq(verifier.GI_WITHDRAWALS(), GIndices.WITHDRAWALS_GLOAS);
        _assertEq(verifier.GI_VALIDATORS_PRE_GLOAS(), GIndices.VALIDATORS_ELECTRA);
        _assertEq(verifier.GI_VALIDATORS(), GIndices.VALIDATORS_GLOAS);
        _assertEq(verifier.GI_BALANCES_PRE_GLOAS(), GIndices.BALANCES_ELECTRA);
        _assertEq(verifier.GI_BALANCES(), GIndices.BALANCES_GLOAS);
        _assertEq(verifier.GI_BLOCK_ROOTS_PRE_GLOAS(), GIndices.BLOCK_ROOTS_ELECTRA);
        _assertEq(verifier.GI_BLOCK_ROOTS(), GIndices.BLOCK_ROOTS_GLOAS);
        _assertEq(verifier.GI_HISTORICAL_SUMMARIES_PRE_GLOAS(), GIndices.HISTORICAL_SUMMARIES_ELECTRA);
        _assertEq(verifier.GI_HISTORICAL_SUMMARIES(), GIndices.HISTORICAL_SUMMARIES_GLOAS);
        _assertEq(verifier.GI_BLOCK_ROOT_IN_SUMMARY(), GIndices.BLOCK_ROOT_IN_SUMMARY);
        assertEq(verifier.FIRST_SUPPORTED_SLOT().unwrap(), FIRST_SLOT.unwrap());
        assertEq(verifier.GLOAS_SLOT().unwrap(), FIRST_SLOT.inc().unwrap());
        assertEq(verifier.CAPELLA_SLOT().unwrap(), 8192);
        assertTrue(verifier.hasRole(verifier.DEFAULT_ADMIN_ROLE(), admin));
        assertFalse(verifier.isPaused());
    }

    function test_constructor_AlignedCapellaSlot(uint64 slot) public {
        Slot capellaSlot = Slot.wrap(slot - (slot % 8192));
        verifier = _newVerifier({
            withdrawalCredentials: someBytes32(),
            moduleAddress: address(module),
            slotsPerEpoch: 32,
            secondsPerSlot: 12,
            firstSupportedSlot: capellaSlot,
            gloasSlot: capellaSlot,
            capellaSlot: capellaSlot,
            adminAddress: admin
        });

        assertEq(verifier.CAPELLA_SLOT().unwrap(), capellaSlot.unwrap());
    }

    function test_constructor_RevertWhen_InvalidChainConfig_SlotsPerEpoch() public {
        vm.expectRevert(IBaseVerifier.InvalidChainConfig.selector);
        _newVerifier(someBytes32(), address(module), 0, 12, FIRST_SLOT, FIRST_SLOT, Slot.wrap(8192), admin);
    }

    function test_constructor_RevertWhen_InvalidChainConfig_SecondsPerSlot() public {
        vm.expectRevert(IBaseVerifier.InvalidChainConfig.selector);
        _newVerifier(someBytes32(), address(module), 32, 0, FIRST_SLOT, FIRST_SLOT, Slot.wrap(8192), admin);
    }

    function test_constructor_RevertWhen_InvalidGloasSlot() public {
        vm.expectRevert(IBaseVerifier.InvalidGloasSlot.selector);
        _newVerifier(someBytes32(), address(module), 32, 12, FIRST_SLOT, FIRST_SLOT.dec(), Slot.wrap(8192), admin);
    }

    function test_constructor_RevertWhen_InvalidCapellaSlot() public {
        vm.expectRevert(IBaseVerifier.InvalidCapellaSlot.selector);
        // The first multiple of 8192 above `FIRST_SLOT`.
        _newVerifier(someBytes32(), address(module), 32, 12, FIRST_SLOT, FIRST_SLOT, Slot.wrap(106_496), admin);
    }

    function test_constructor_RevertWhen_UnalignedCapellaSlot(uint64 slot) public {
        slot = uint64(bound(slot, 1, FIRST_SLOT.unwrap()));
        vm.assume(slot % 8192 != 0);

        vm.expectRevert(IBaseVerifier.InvalidCapellaSlot.selector);
        _newVerifier(someBytes32(), address(module), 32, 12, FIRST_SLOT, FIRST_SLOT, Slot.wrap(slot), admin);
    }

    function test_constructor_RevertWhen_ZeroModuleAddress() public {
        vm.expectRevert(IBaseVerifier.ZeroModuleAddress.selector);
        _newVerifier(someBytes32(), address(0), 32, 12, FIRST_SLOT, FIRST_SLOT, Slot.wrap(8192), admin);
    }

    function test_constructor_RevertWhen_ZeroWithdrawalCredentials() public {
        vm.expectRevert(IBaseVerifier.ZeroWithdrawalCredentials.selector);
        _newVerifier(bytes32(0), address(module), 32, 12, FIRST_SLOT, FIRST_SLOT, Slot.wrap(8192), admin);
    }

    function test_constructor_RevertWhen_ZeroAdminAddress() public {
        vm.expectRevert(IBaseVerifier.ZeroAdminAddress.selector);
        _newVerifier(someBytes32(), address(module), 32, 12, FIRST_SLOT, FIRST_SLOT, Slot.wrap(8192), address(0));
    }

    function _assertEq(GIndex actual, GIndex expected) internal pure {
        assertEq(GIndex.unwrap(actual), GIndex.unwrap(expected));
    }
}

abstract contract BaseVerifierPauseTest is BaseVerifierTestBase {
    function setUp() public {
        _setUpActors();
        _deployVerifier(someBytes32(), Slot.wrap(100_500), Slot.wrap(100_500));
    }

    function test_pause() public {
        assertFalse(verifier.isPaused());
        vm.prank(admin);
        verifier.pauseFor(100_500);
        assertTrue(verifier.isPaused());
    }

    function test_resume() public {
        _pause();
        assertTrue(verifier.isPaused());

        vm.prank(admin);
        verifier.resume();
        assertFalse(verifier.isPaused());
    }

    function test_pause_RevertWhen_NoRole() public {
        expectRoleRevert(stranger, verifier.PAUSE_ROLE());
        vm.prank(stranger);
        verifier.pauseFor(100_500);
    }

    function test_pause_RevertWhen_Paused() public {
        _pause();

        vm.expectRevert(PausableUntil.ResumedExpected.selector);
        vm.prank(admin);
        verifier.pauseFor(100_500);
    }

    function test_resume_RevertWhen_NoRole() public {
        _pause();

        expectRoleRevert(stranger, verifier.RESUME_ROLE());
        vm.prank(stranger);
        verifier.resume();
    }

    function test_resume_RevertWhen_NotPaused() public {
        vm.expectRevert(PausableUntil.PausedExpected.selector);
        vm.prank(admin);
        verifier.resume();
    }

    function test_processSlashedProof_RevertWhen_Paused() public {
        _pause();

        IBaseVerifier.ProcessSlashedInput memory emptyInput;
        vm.expectRevert(PausableUntil.ResumedExpected.selector);
        verifier.processSlashedProof(emptyInput);
    }

    function test_processExitProof_RevertWhen_Paused() public {
        _pause();

        IBaseVerifier.ProcessExitInput memory emptyInput;
        vm.expectRevert(PausableUntil.ResumedExpected.selector);
        verifier.processExitProof(emptyInput);
    }

    function test_processBalanceProof_RevertWhen_Paused() public {
        _pause();

        IBaseVerifier.ProcessBalanceProofInput memory emptyInput;
        vm.expectRevert(PausableUntil.ResumedExpected.selector);
        verifier.processBalanceProof(emptyInput);
    }
}

abstract contract BaseVerifierSlashingTest is BaseVerifierTestBase {
    struct Fixture {
        bytes32 blockRoot;
        IBaseVerifier.ProcessSlashedInput data;
    }

    Fixture internal fixture;

    function setUp() public {
        _loadFixture(0);
        _setUpActors();

        // Both the initial slashing and the withdrawable-slot fixture use the pre-Gloas layout.
        _deployVerifier(
            someBytes32(),
            Slot.wrap(8192),
            Slot.wrap(fixture.data.validator.object.withdrawableEpoch * 32 + 1)
        );

        _setMocks();
    }

    function test_processSlashedProof_HappyPath() public {
        vm.expectCall(
            address(module),
            abi.encodeCall(
                IBaseModule.reportValidatorSlashing,
                (
                    fixture.data.validator.nodeOperatorId,
                    fixture.data.validator.keyIndex,
                    (uint256(fixture.data.validator.object.withdrawableEpoch) *
                        32 -
                        fixture.data.recentBlock.header.slot.unwrap()) * 12
                )
            )
        );

        verifier.processSlashedProof(fixture.data);
    }

    function test_processSlashedProof_HappyPath_AlreadyWithdrawable() public {
        _loadFixture(fixture.data.validator.object.withdrawableEpoch);
        _setMocks();

        vm.expectCall(
            address(module),
            abi.encodeCall(
                IBaseModule.reportValidatorSlashing,
                (fixture.data.validator.nodeOperatorId, fixture.data.validator.keyIndex, 0)
            )
        );

        verifier.processSlashedProof(fixture.data);
    }

    function test_processSlashedProof_RevertWhen_RecentBlockSlotUnsupported() public {
        fixture.data.recentBlock.header.slot = verifier.FIRST_SUPPORTED_SLOT().dec();

        vm.expectRevert(
            abi.encodeWithSelector(IBaseVerifier.UnsupportedSlot.selector, fixture.data.recentBlock.header.slot)
        );
        verifier.processSlashedProof(fixture.data);
    }

    function test_processSlashedProof_RevertWhen_InvalidBlockHeader() public {
        vm.mockCall(
            verifier.BEACON_ROOTS(),
            abi.encode(fixture.data.recentBlock.rootsTimestamp),
            abi.encode(someBytes32())
        );

        vm.expectRevert(IBaseVerifier.InvalidBlockHeader.selector);
        verifier.processSlashedProof(fixture.data);
    }

    function test_processSlashedProof_RevertWhen_RootNotFound() public {
        vm.mockCallRevert(verifier.BEACON_ROOTS(), abi.encode(fixture.data.recentBlock.rootsTimestamp), "");

        vm.expectRevert(IBaseVerifier.RootNotFound.selector);
        verifier.processSlashedProof(fixture.data);
    }

    function test_processSlashedProof_RevertWhen_NotSlashed() public {
        fixture.data.validator.object.slashed = false;

        vm.expectRevert(IBaseVerifier.ValidatorIsNotSlashed.selector);
        verifier.processSlashedProof(fixture.data);
    }

    function test_processSlashedProof_RevertWhen_InvalidPublicKey() public {
        fixture.data.validator.object.pubkey = hex"deadbeef";

        vm.expectRevert(IBaseVerifier.InvalidPublicKey.selector);
        verifier.processSlashedProof(fixture.data);
    }

    function test_processSlashedProof_RevertWhen_InvalidValidatorObject() public {
        fixture.data.validator.object.effectiveBalance += 1;

        vm.expectRevert(SSZ.InvalidProof.selector);
        verifier.processSlashedProof(fixture.data);
    }

    function test_processSlashedProof_RevertWhen_Paused() public {
        _pause();

        vm.expectRevert(PausableUntil.ResumedExpected.selector, address(verifier));
        verifier.processSlashedProof(fixture.data);
    }

    function _setMocks() internal {
        vm.mockCall(
            verifier.BEACON_ROOTS(),
            abi.encode(fixture.data.recentBlock.rootsTimestamp),
            abi.encode(fixture.blockRoot)
        );

        vm.mockCall(
            address(module),
            abi.encodeWithSelector(
                IBaseModule.getSigningKeys.selector,
                fixture.data.validator.nodeOperatorId,
                fixture.data.validator.keyIndex
            ),
            abi.encode(fixture.data.validator.object.pubkey)
        );

        vm.mockCall(address(module), abi.encodeWithSelector(IBaseModule.reportValidatorSlashing.selector), "");
    }

    function _loadFixture(uint64 recentEpoch) internal {
        string[] memory cmd = new string[](4);
        cmd[0] = "node";
        cmd[1] = "--no-warnings";
        cmd[2] = "test/fixtures/Verifier/slashing.mjs";
        cmd[3] = vm.toString(uint256(recentEpoch));
        fixture = abi.decode(vm.ffi(cmd), (Fixture));
    }

    function ffi_interface(Fixture memory) external {}
}

abstract contract BaseVerifierExitProofTest is BaseVerifierTestBase {
    Slot internal constant FIRST_SLOT = Slot.wrap(16_384);
    Slot internal constant GLOAS_SLOT = Slot.wrap(32_768);
    bytes32 internal constant WITHDRAWAL_CREDENTIALS = bytes32(uint256(1));
    uint32 internal constant OPERATOR_ID = 3;
    uint32 internal constant KEY_INDEX = 7;

    function setUp() public {
        _setUpActors();
        _deployVerifier(WITHDRAWAL_CREDENTIALS, FIRST_SLOT, GLOAS_SLOT);
        vm.mockCall(address(module), abi.encodeCall(IBaseModule.reportValidatorExited, (OPERATOR_ID, KEY_INDEX)), "");
    }

    function test_processExitProof_ScheduledBeforeExitEpoch_PreGloas() public {
        IBaseVerifier.ProcessExitInput memory proof = _proof(BeaconProofs.ValidatorStatus.Exiting, false);
        assertGt(proof.validator.object.exitEpoch, proof.recentBlock.header.slot.unwrap() / 32);
        vm.expectCall(address(module), abi.encodeCall(IBaseModule.reportValidatorExited, (OPERATOR_ID, KEY_INDEX)));

        verifier.processExitProof(proof);
    }

    function test_processExitProof_ScheduledAtGloasFork() public {
        IBaseVerifier.ProcessExitInput memory proof = _proof(BeaconProofs.ValidatorStatus.Exiting, true);
        assertEq(proof.recentBlock.header.slot.unwrap(), GLOAS_SLOT.unwrap());
        vm.expectCall(address(module), abi.encodeCall(IBaseModule.reportValidatorExited, (OPERATOR_ID, KEY_INDEX)));

        verifier.processExitProof(proof);
    }

    function test_processExitProof_RevertWhen_RecentBlockSlotUnsupported() public {
        IBaseVerifier.ProcessExitInput memory proof = _proof(BeaconProofs.ValidatorStatus.Exiting, true);
        proof.recentBlock.header.slot = FIRST_SLOT.dec();
        vm.expectRevert(abi.encodeWithSelector(IBaseVerifier.UnsupportedSlot.selector, FIRST_SLOT.dec()));

        verifier.processExitProof(proof);
    }

    function test_processExitProof_RevertWhen_NoExitScheduled() public {
        IBaseVerifier.ProcessExitInput memory proof = _proof(BeaconProofs.ValidatorStatus.Active, true);
        assertEq(proof.validator.object.exitEpoch, FAR_FUTURE_EPOCH);
        vm.expectRevert(IBaseVerifier.ValidatorIsNotExiting.selector);

        verifier.processExitProof(proof);
    }

    function test_processExitProof_RevertWhen_ExitEpochIsForged() public {
        IBaseVerifier.ProcessExitInput memory proof = _proof(BeaconProofs.ValidatorStatus.Active, true);
        proof.validator.object.exitEpoch = proof.recentBlock.header.slot.unwrap() / 32 + 5;
        vm.expectRevert(SSZ.InvalidProof.selector);

        verifier.processExitProof(proof);
    }

    function test_processExitProof_RevertWhen_InvalidPublicKey() public {
        IBaseVerifier.ProcessExitInput memory proof = _proof(BeaconProofs.ValidatorStatus.Exiting, true);
        proof.validator.object.pubkey[0] = 0xff;
        vm.expectRevert(IBaseVerifier.InvalidPublicKey.selector);

        verifier.processExitProof(proof);
    }

    function test_processExitProof_RevertWhen_InvalidBlockHeader() public {
        IBaseVerifier.ProcessExitInput memory proof = _proof(BeaconProofs.ValidatorStatus.Exiting, true);
        proof.recentBlock.header.bodyRoot = bytes32(0);
        vm.expectRevert(IBaseVerifier.InvalidBlockHeader.selector);

        verifier.processExitProof(proof);
    }

    function test_processExitProof_RevertWhen_Paused() public {
        IBaseVerifier.ProcessExitInput memory proof = _proof(BeaconProofs.ValidatorStatus.Exiting, true);
        _pause();
        vm.expectRevert(PausableUntil.ResumedExpected.selector);

        verifier.processExitProof(proof);
    }

    function _proof(
        BeaconProofs.ValidatorStatus status,
        bool gloas
    ) private returns (IBaseVerifier.ProcessExitInput memory) {
        bytes memory pubkey = new bytes(48);
        BeaconProofs.ValidatorProof memory proof = BeaconProofs.getValidatorProof({
            pubkey: pubkey,
            withdrawalCredentials: WITHDRAWAL_CREDENTIALS,
            firstSupportedSlot: FIRST_SLOT,
            gloasSlot: gloas ? GLOAS_SLOT : Slot.wrap(BeaconProofs.GLOAS_NOT_SCHEDULED),
            balance: 32 ether,
            status: status
        });
        uint64 rootsTimestamp = uint64(block.timestamp);
        vm.mockCall(verifier.BEACON_ROOTS(), abi.encode(rootsTimestamp), abi.encode(proof.blockRoot));
        vm.mockCall(
            address(module),
            abi.encodeCall(IBaseModule.getSigningKeys, (OPERATOR_ID, KEY_INDEX, 1)),
            abi.encode(pubkey)
        );
        return
            IBaseVerifier.ProcessExitInput({
                validator: IBaseVerifier.ValidatorWitness({
                    index: proof.validatorIndex,
                    nodeOperatorId: OPERATOR_ID,
                    keyIndex: KEY_INDEX,
                    object: proof.validator,
                    proof: proof.validatorProof
                }),
                recentBlock: IBaseVerifier.RecentHeaderWitness({ header: proof.header, rootsTimestamp: rootsTimestamp })
            });
    }
}

abstract contract BaseVerifierBalanceProofTest is BaseVerifierTestBase {
    using SSZ for BeaconBlockHeader;

    // The validator balance in the fixture state, see `test/fixtures/Verifier/balance.mjs`.
    uint256 internal constant FIXTURE_BALANCE = 64 ether;

    struct Fixture {
        bytes32 blockRoot;
        IBaseVerifier.ProcessBalanceProofInput data;
    }

    Fixture internal fixture;

    function setUp() public {
        _loadFixture("gloas");
        _setUpActors();

        Slot slot = fixture.data.balanceBlock.header.slot;
        _deployVerifier(someBytes32(), slot.dec(), slot.dec());

        _setMocks();
    }

    function test_processBalanceProof_RevertWhen_UnsupportedSlot_BalanceBlock() public {
        fixture.data.balanceBlock.header.slot = verifier.FIRST_SUPPORTED_SLOT().dec();

        vm.expectRevert(
            abi.encodeWithSelector(IBaseVerifier.UnsupportedSlot.selector, fixture.data.balanceBlock.header.slot)
        );
        verifier.processBalanceProof(fixture.data);
    }

    function test_processBalanceProof_RevertWhen_InvalidBlockHeader() public {
        vm.mockCall(
            verifier.BEACON_ROOTS(),
            abi.encode(fixture.data.recentBlock.rootsTimestamp),
            abi.encode(someBytes32())
        );

        vm.expectRevert(IBaseVerifier.InvalidBlockHeader.selector);
        verifier.processBalanceProof(fixture.data);
    }

    function test_processBalanceProof_RevertWhen_RootNotFound() public {
        vm.mockCallRevert(verifier.BEACON_ROOTS(), abi.encode(fixture.data.recentBlock.rootsTimestamp), "");

        vm.expectRevert(IBaseVerifier.RootNotFound.selector);
        verifier.processBalanceProof(fixture.data);
    }

    function test_processBalanceProof_RevertWhen_InvalidBalanceBlock() public {
        fixture.data.balanceBlock.header.parentRoot = someBytes32();

        vm.expectRevert(SSZ.InvalidProof.selector);
        verifier.processBalanceProof(fixture.data);
    }

    function test_processBalanceProof_RevertWhen_BlockRootNotInRange() public {
        _deployVerifier(someBytes32(), Slot.wrap(0), Slot.wrap(0));
        _setMocks();

        fixture.data.balanceBlock.header.slot = fixture.data.recentBlock.header.slot;
        vm.expectRevert(IBaseVerifier.BlockRootNotInRange.selector);
        verifier.processBalanceProof(fixture.data);

        fixture.data.balanceBlock.header.slot = fixture.data.recentBlock.header.slot.inc();
        vm.expectRevert(IBaseVerifier.BlockRootNotInRange.selector);
        verifier.processBalanceProof(fixture.data);

        fixture.data.balanceBlock.header.slot = Slot.wrap(fixture.data.recentBlock.header.slot.unwrap() - 8192 - 1);
        vm.expectRevert(IBaseVerifier.BlockRootNotInRange.selector);
        verifier.processBalanceProof(fixture.data);
    }

    function test_processBalanceProof_RevertWhen_ValidatorIsWithdrawable() public {
        fixture.data.validator.object.withdrawableEpoch = fixture.data.balanceBlock.header.slot.unwrap() / 32;

        vm.expectRevert(IBaseVerifier.ValidatorIsWithdrawable.selector);
        verifier.processBalanceProof(fixture.data);
    }

    function test_processBalanceProof_RevertWhen_InvalidPublicKey() public {
        fixture.data.validator.object.pubkey = hex"deadbeef";

        vm.expectRevert(IBaseVerifier.InvalidPublicKey.selector);
        verifier.processBalanceProof(fixture.data);
    }

    function test_processBalanceProof_RevertWhen_InvalidValidatorObject() public {
        fixture.data.validator.object.effectiveBalance += 1;

        vm.expectRevert(SSZ.InvalidProof.selector);
        verifier.processBalanceProof(fixture.data);
    }

    function test_processBalanceProof_RevertWhen_InvalidBalanceNode() public {
        fixture.data.balance.node = someBytes32();

        vm.expectRevert(SSZ.InvalidProof.selector);
        verifier.processBalanceProof(fixture.data);
    }

    function test_processBalanceProof_RevertWhen_Paused() public {
        _pause();

        vm.expectRevert(PausableUntil.ResumedExpected.selector);
        verifier.processBalanceProof(fixture.data);
    }

    function _setMocks() internal {
        vm.mockCall(
            verifier.BEACON_ROOTS(),
            abi.encode(fixture.data.recentBlock.rootsTimestamp),
            abi.encode(fixture.blockRoot)
        );

        vm.mockCall(
            address(module),
            abi.encodeWithSelector(
                IBaseModule.getSigningKeys.selector,
                fixture.data.validator.nodeOperatorId,
                fixture.data.validator.keyIndex
            ),
            abi.encode(fixture.data.validator.object.pubkey)
        );
    }

    /// @dev Proves an electra state with Gloas yet to come.
    function _setUpForkBeforeGloas() internal {
        _loadFixture("electra");
        _deployVerifier(
            someBytes32(),
            fixture.data.balanceBlock.header.slot.dec(),
            fixture.data.recentBlock.header.slot.inc()
        );
        _setMocks();
    }

    /// @dev Proves the state of the first Gloas slot.
    function _setUpForkAtGloas() internal {
        Slot slot = fixture.data.balanceBlock.header.slot;
        _deployVerifier(someBytes32(), slot.dec(), slot);
        _setMocks();
    }

    function _loadFixture(string memory fork) internal {
        string[] memory cmd = new string[](4);
        cmd[0] = "node";
        cmd[1] = "--no-warnings";
        cmd[2] = "test/fixtures/Verifier/balance.mjs";
        cmd[3] = fork;
        fixture = abi.decode(vm.ffi(cmd), (Fixture));
    }

    function ffi_interface(Fixture memory) external {}
}

contract BaseVerifierTestable is BaseVerifier {
    constructor(
        bytes32 withdrawalCredentials,
        address module,
        uint64 slotsPerEpoch,
        uint64 secondsPerSlot,
        Slot firstSupportedSlot,
        Slot gloasSlot,
        Slot capellaSlot,
        address admin
    )
        BaseVerifier(
            withdrawalCredentials,
            module,
            slotsPerEpoch,
            secondsPerSlot,
            firstSupportedSlot,
            gloasSlot,
            capellaSlot,
            admin
        )
    {}

    function processBalanceProof(ProcessBalanceProofInput calldata data) external view {
        _processRecentBalanceProof(data);
    }

    function getValidatorGI(uint256 offset, Slot stateSlot) external view returns (GIndex) {
        return _getValidatorGI(offset, stateSlot);
    }

    function getWithdrawalGI(uint256 offset, Slot stateSlot) external view returns (GIndex) {
        return _getWithdrawalGI(offset, stateSlot);
    }

    function getValidatorBalanceGI(uint256 offset, Slot stateSlot) external view returns (GIndex) {
        return _getValidatorBalanceGI(offset, stateSlot);
    }

    function getHistoricalBlockRootGI(Slot recentSlot, Slot targetSlot) external view returns (GIndex) {
        return _getHistoricalBlockRootGI(recentSlot, targetSlot);
    }

    function getBlockRootsBlockGI(Slot recentSlot, Slot targetSlot) external view returns (GIndex) {
        return _getBlockRootsBlockGI(recentSlot, targetSlot);
    }

    function verifyValidatorBalance(
        uint256 validatorIndex,
        bytes32 balanceNode,
        bytes32 stateRoot,
        Slot stateSlot,
        bytes32[] calldata proof
    ) external view returns (uint256) {
        return _verifyValidatorBalance(validatorIndex, balanceNode, stateRoot, stateSlot, proof);
    }

    function getValidatorBalanceNodeInfo(
        bytes32 balanceNode,
        uint256 validatorIndex,
        Slot stateSlot
    ) external view returns (GIndex gI, uint256 balance) {
        return _getValidatorBalanceNodeInfo(balanceNode, validatorIndex, stateSlot);
    }

    function getParentBlockRoot(uint64 blockTimestamp) external view returns (bytes32) {
        return _getParentBlockRoot(blockTimestamp);
    }
}

contract BaseVerifierGIndexTest is Test, Utilities {
    BaseVerifierTestable public verifier;
    address public admin;
    Stub public module;

    function setUp() public virtual {
        module = new Stub();
        admin = nextAddress("ADMIN");

        verifier = new BaseVerifierTestable({
            withdrawalCredentials: someBytes32(),
            module: address(module),
            slotsPerEpoch: 32,
            secondsPerSlot: 12,
            firstSupportedSlot: Slot.wrap(8192),
            gloasSlot: Slot.wrap(8192 * 13),
            capellaSlot: Slot.wrap(8192),
            admin: admin
        });

        assertTrue(verifier.GLOAS_SLOT() > verifier.FIRST_SUPPORTED_SLOT());
    }

    function test_getValidatorGI_BeforeForkChange() public view {
        Slot[] memory slots = new Slot[](3);

        slots[0] = verifier.FIRST_SUPPORTED_SLOT();
        slots[1] = verifier.FIRST_SUPPORTED_SLOT().inc();
        slots[2] = verifier.GLOAS_SLOT().dec();

        GIndex gI;

        for (uint256 i = 0; i < slots.length; i++) {
            Slot slot = slots[i];

            gI = verifier.getValidatorGI(0, slot);
            assertEq(gI.unwrap(), 0x960000000000);

            gI = verifier.getValidatorGI(1, slot);
            assertEq(gI.unwrap(), 0x960000000001);

            gI = verifier.getValidatorGI(16, slot);
            assertEq(gI.unwrap(), 0x960000000010);

            gI = verifier.getValidatorGI(17, slot);
            assertEq(gI.unwrap(), 0x960000000011);

            gI = verifier.getValidatorGI((2 ** 40) - 1, slot);
            assertEq(gI.unwrap(), 0x96ffffffffff);
        }
    }

    // Expected gindices computed off-chain via remerkleable's
    // `to_gindex_progressive(i)` concatenated with real Gloas
    // `BeaconState.validators` gindex (0x166).
    function test_getValidatorGI_AfterForkChange() public view {
        Slot[] memory slots = new Slot[](3);

        slots[0] = verifier.GLOAS_SLOT();
        slots[1] = verifier.GLOAS_SLOT().inc();
        slots[2] = Slot.wrap(type(uint64).max);

        GIndex gI;

        for (uint256 i = 0; i < slots.length; i++) {
            Slot slot = slots[i];

            gI = verifier.getValidatorGI(0, slot);
            assertEq(gI.unwrap(), 0x598);

            gI = verifier.getValidatorGI(1, slot);
            assertEq(gI.unwrap(), 0x2cc8);

            gI = verifier.getValidatorGI(16, slot);
            assertEq(gI.unwrap(), 0x1666b);

            gI = verifier.getValidatorGI(17, slot);
            assertEq(gI.unwrap(), 0x1666c);

            gI = verifier.getValidatorGI((2 ** 40) - 1, slot);
            assertEq(gI.unwrap(), 0x599ffffeaaaaaaaaaa);
        }
    }

    function test_getWithdrawalGI_BeforeForkChange() public view {
        Slot[] memory slots = new Slot[](3);

        slots[0] = verifier.FIRST_SUPPORTED_SLOT();
        slots[1] = verifier.FIRST_SUPPORTED_SLOT().inc();
        slots[2] = verifier.GLOAS_SLOT().dec();

        GIndex gI;

        for (uint256 i = 0; i < slots.length; i++) {
            Slot slot = slots[i];

            gI = verifier.getWithdrawalGI(0, slot);
            assertEq(gI.unwrap(), 0x161c0);

            gI = verifier.getWithdrawalGI(1, slot);
            assertEq(gI.unwrap(), 0x161c1);

            gI = verifier.getWithdrawalGI(15, slot);
            assertEq(gI.unwrap(), 0x161cf);
        }
    }

    // Expected gindices computed off-chain via remerkleable's
    // `to_gindex_progressive(i)` concatenated with real Gloas
    // `BeaconState.payload_expected_withdrawals` gindex (0xb97).
    function test_getWithdrawalGI_AfterForkChange() public view {
        Slot[] memory slots = new Slot[](3);

        slots[0] = verifier.GLOAS_SLOT();
        slots[1] = verifier.GLOAS_SLOT().inc();
        slots[2] = Slot.wrap(type(uint64).max);

        GIndex gI;

        for (uint256 i = 0; i < slots.length; i++) {
            Slot slot = slots[i];

            gI = verifier.getWithdrawalGI(0, slot);
            assertEq(gI.unwrap(), 0x2e5c);

            gI = verifier.getWithdrawalGI(1, slot);
            assertEq(gI.unwrap(), 0x172e8);

            gI = verifier.getWithdrawalGI(15, slot);
            assertEq(gI.unwrap(), 0xb976a);
        }
    }

    function test_getValidatorBalanceGI_BeforeForkChange() public view {
        Slot[] memory slots = new Slot[](3);

        slots[0] = verifier.FIRST_SUPPORTED_SLOT();
        slots[1] = verifier.FIRST_SUPPORTED_SLOT().inc();
        slots[2] = verifier.GLOAS_SLOT().dec();

        GIndex gI;

        for (uint256 i = 0; i < slots.length; i++) {
            Slot slot = slots[i];

            gI = verifier.getValidatorBalanceGI(0, slot);
            assertEq(gI.unwrap(), 0x260000000000);

            gI = verifier.getValidatorBalanceGI(1, slot);
            assertEq(gI.unwrap(), 0x260000000001);

            gI = verifier.getValidatorBalanceGI(16, slot);
            assertEq(gI.unwrap(), 0x260000000010);

            gI = verifier.getValidatorBalanceGI(17, slot);
            assertEq(gI.unwrap(), 0x260000000011);

            // Max balance-node index: balances are packed 4 uint64 per node, so the
            // node tree depth is log2(VALIDATOR_REGISTRY_LIMIT / 4) = 38.
            gI = verifier.getValidatorBalanceGI((2 ** 38) - 1, slot);
            assertEq(gI.unwrap(), 0x263fffffffff);
        }
    }

    function test_getValidatorBalanceGI_AfterForkChange() public view {
        Slot[] memory slots = new Slot[](3);

        slots[0] = verifier.GLOAS_SLOT();
        slots[1] = verifier.GLOAS_SLOT().inc();
        slots[2] = Slot.wrap(type(uint64).max);

        GIndex gI;

        for (uint256 i = 0; i < slots.length; i++) {
            Slot slot = slots[i];

            gI = verifier.getValidatorBalanceGI(0, slot);
            assertEq(gI.unwrap(), 0x59c);

            gI = verifier.getValidatorBalanceGI(1, slot);
            assertEq(gI.unwrap(), 0x2ce8);

            gI = verifier.getValidatorBalanceGI(16, slot);
            assertEq(gI.unwrap(), 0x1676b);

            gI = verifier.getValidatorBalanceGI(17, slot);
            assertEq(gI.unwrap(), 0x1676c);

            gI = verifier.getValidatorBalanceGI((2 ** 38) - 1, slot);
            assertEq(gI.unwrap(), 0xb3bffffaaaaaaaaaa);
        }
    }

    function test_getHistoricalBlockRootGI_RecentSlotBeforeGloas() public view {
        Slot recentSlot = verifier.GLOAS_SLOT().dec();
        Slot targetSlot;

        GIndex gI;

        targetSlot = Slot.wrap(8192);
        // historicalSummaries[0].blockRoots[0]
        gI = verifier.getHistoricalBlockRootGI(recentSlot, targetSlot);
        assertEq(gI.unwrap(), 0x2d8000000000);

        targetSlot = Slot.wrap(8193);
        // historicalSummaries[0].blockRoots[1]
        gI = verifier.getHistoricalBlockRootGI(recentSlot, targetSlot);
        assertEq(gI.unwrap(), 0x2d8000000001);

        targetSlot = Slot.wrap(49042);
        // historicalSummaries[4].blockRoots[8082]
        gI = verifier.getHistoricalBlockRootGI(recentSlot, targetSlot);
        assertEq(gI.unwrap(), 0x2d8000011f92);
    }

    function test_getHistoricalBlockRootGI_RecentSlotAfterGloas() public view {
        Slot recentSlot = verifier.GLOAS_SLOT().add(8192);
        Slot targetSlot;

        GIndex gI;

        targetSlot = Slot.wrap(8192 + 0);
        // historicalSummaries[0].blockRoots[0]
        gI = verifier.getHistoricalBlockRootGI(recentSlot, targetSlot);
        assertEq(gI.unwrap(), 0x5c30000000000);

        targetSlot = Slot.wrap(8192 + 1);
        // historicalSummaries[0].blockRoots[1]
        gI = verifier.getHistoricalBlockRootGI(recentSlot, targetSlot);
        assertEq(gI.unwrap(), 0x5c30000000001);

        targetSlot = Slot.wrap(8192 + 8192 * 4 + 8082);
        // historicalSummaries[4].blockRoots[8082]
        gI = verifier.getHistoricalBlockRootGI(recentSlot, targetSlot);
        assertEq(gI.unwrap(), 0x5c30000011f92);

        recentSlot = Slot.wrap(type(uint64).max);
        // The last slot a historical summary might be created for.
        targetSlot = Slot.wrap(8192 + 2 ** 24 * 8192 - 1);
        // historicalSummaries[16777215].blockRoots[8191]
        gI = verifier.getHistoricalBlockRootGI(recentSlot, targetSlot);
        assertEq(gI.unwrap(), 0x5c33fffffdfff);
    }

    function test_getHistoricalBlockRootGI_RevertWhen_SummaryCannotExist() public {
        Slot recentSlot;
        Slot targetSlot;

        targetSlot = Slot.wrap(8192);
        recentSlot = Slot.wrap(8192);
        vm.expectRevert(IBaseVerifier.HistoricalSummaryDoesNotExist.selector);
        verifier.getHistoricalBlockRootGI(recentSlot, targetSlot);

        targetSlot = Slot.wrap(8192);
        recentSlot = Slot.wrap(8193);
        vm.expectRevert(IBaseVerifier.HistoricalSummaryDoesNotExist.selector);
        verifier.getHistoricalBlockRootGI(recentSlot, targetSlot);

        targetSlot = Slot.wrap(8192);
        recentSlot = Slot.wrap(8192 + 8191);
        vm.expectRevert(IBaseVerifier.HistoricalSummaryDoesNotExist.selector);
        verifier.getHistoricalBlockRootGI(recentSlot, targetSlot);

        targetSlot = Slot.wrap(8192);
        recentSlot = Slot.wrap(8191);
        vm.expectRevert(IBaseVerifier.HistoricalSummaryDoesNotExist.selector);
        verifier.getHistoricalBlockRootGI(recentSlot, targetSlot);
    }

    function test_getBlockRootsBlockGI_RecentSlotBeforeGloas() public view {
        Slot recentSlot = verifier.GLOAS_SLOT().dec(); // 13 * 8192 - 1 = 106495
        Slot targetSlot;

        GIndex gI;

        // block_roots[8190]
        targetSlot = recentSlot.dec();
        gI = verifier.getBlockRootsBlockGI(recentSlot, targetSlot);
        assertEq(gI.unwrap(), 0x8bffe);

        // block_roots[0]
        targetSlot = Slot.wrap(8192 * 12);
        gI = verifier.getBlockRootsBlockGI(recentSlot, targetSlot);
        assertEq(gI.unwrap(), 0x8a000);

        // block_roots[1]
        targetSlot = Slot.wrap(8192 * 12 + 1);
        gI = verifier.getBlockRootsBlockGI(recentSlot, targetSlot);
        assertEq(gI.unwrap(), 0x8a001);

        // block_roots[8191]
        targetSlot = Slot.wrap(recentSlot.unwrap() - 8192);
        gI = verifier.getBlockRootsBlockGI(recentSlot, targetSlot);
        assertEq(gI.unwrap(), 0x8bfff);
    }

    function test_getBlockRootsBlockGI_RecentSlotAfterGloas() public view {
        Slot recentSlot = verifier.GLOAS_SLOT().add(8192);
        Slot targetSlot;

        GIndex gI;

        // block_roots[8191]
        targetSlot = recentSlot.dec();
        gI = verifier.getBlockRootsBlockGI(recentSlot, targetSlot);
        assertEq(gI.unwrap(), 0x2c1fff);

        // block_roots[0]
        targetSlot = Slot.wrap(8192 * 13);
        gI = verifier.getBlockRootsBlockGI(recentSlot, targetSlot);
        assertEq(gI.unwrap(), 0x2c0000);

        // block_roots[3504]
        targetSlot = Slot.wrap(8192 * 13 + 3504);
        gI = verifier.getBlockRootsBlockGI(recentSlot, targetSlot);
        assertEq(gI.unwrap(), 0x2c0db0);

        // block_roots[8190]
        recentSlot = Slot.wrap(type(uint64).max);
        targetSlot = recentSlot.dec();
        gI = verifier.getBlockRootsBlockGI(recentSlot, targetSlot);
        assertEq(gI.unwrap(), 0x2c1ffe);
    }

    function test_getBlockRootsBlockGI_RevertWhen_OutOfRange() public {
        Slot recentSlot;
        Slot targetSlot;

        // target == recent: the recent block's own root is not yet in its state's ring buffer.
        recentSlot = verifier.GLOAS_SLOT().dec();
        targetSlot = recentSlot;
        vm.expectRevert(IBaseVerifier.BlockRootNotInRange.selector);
        verifier.getBlockRootsBlockGI(recentSlot, targetSlot);

        // target > recent.
        recentSlot = verifier.GLOAS_SLOT();
        targetSlot = recentSlot.inc();
        vm.expectRevert(IBaseVerifier.BlockRootNotInRange.selector);
        verifier.getBlockRootsBlockGI(recentSlot, targetSlot);

        // distance > SLOTS_PER_HISTORICAL_ROOT: target = recent - 8193.
        recentSlot = Slot.wrap(20000);
        targetSlot = Slot.wrap(recentSlot.unwrap() - 8193);
        vm.expectRevert(IBaseVerifier.BlockRootNotInRange.selector);
        verifier.getBlockRootsBlockGI(recentSlot, targetSlot);
    }
}

contract BaseVerifierGIndexCapellaZeroTest is Test, Utilities {
    BaseVerifierTestable public verifier;
    address public admin;
    Stub public module;

    function setUp() public {
        module = new Stub();
        admin = nextAddress("ADMIN");

        verifier = new BaseVerifierTestable({
            withdrawalCredentials: someBytes32(),
            module: address(module),
            slotsPerEpoch: 32,
            secondsPerSlot: 12,
            firstSupportedSlot: Slot.wrap(0),
            gloasSlot: Slot.wrap(8192 * 13),
            capellaSlot: Slot.wrap(0),
            admin: admin
        });
    }

    function test_getHistoricalBlockRootGI_BeforeGloas() public view {
        Slot recentSlot = verifier.GLOAS_SLOT().dec();
        Slot targetSlot;

        GIndex gI;

        targetSlot = Slot.wrap(8191);
        // historicalSummaries[0].blockRoots[8191]
        gI = verifier.getHistoricalBlockRootGI(recentSlot, targetSlot);
        assertEq(gI.unwrap(), 0x2d8000001fff);

        targetSlot = Slot.wrap(8192);
        // historicalSummaries[1].blockRoots[0]
        gI = verifier.getHistoricalBlockRootGI(recentSlot, targetSlot);
        assertEq(gI.unwrap(), 0x2d8000004000);

        targetSlot = Slot.wrap(8193);
        // historicalSummaries[1].blockRoots[1]
        gI = verifier.getHistoricalBlockRootGI(recentSlot, targetSlot);
        assertEq(gI.unwrap(), 0x2d8000004001);

        targetSlot = Slot.wrap(49042);
        // historicalSummaries[5].blockRoots[8082]
        gI = verifier.getHistoricalBlockRootGI(recentSlot, targetSlot);
        assertEq(gI.unwrap(), 0x2d8000015f92);
    }

    function test_getHistoricalBlockRootGI_AfterGloas() public view {
        Slot recentSlot = verifier.GLOAS_SLOT().add(8192);
        Slot targetSlot;

        GIndex gI;

        targetSlot = Slot.wrap(8191);
        // historicalSummaries[0].blockRoots[8191]
        gI = verifier.getHistoricalBlockRootGI(recentSlot, targetSlot);
        assertEq(gI.unwrap(), 0x5c30000001fff);

        targetSlot = Slot.wrap(8192);
        // historicalSummaries[1].blockRoots[0]
        gI = verifier.getHistoricalBlockRootGI(recentSlot, targetSlot);
        assertEq(gI.unwrap(), 0x5c30000004000);

        targetSlot = Slot.wrap(8193);
        // historicalSummaries[1].blockRoots[1]
        gI = verifier.getHistoricalBlockRootGI(recentSlot, targetSlot);
        assertEq(gI.unwrap(), 0x5c30000004001);

        targetSlot = Slot.wrap(49042);
        // historicalSummaries[5].blockRoots[8082]
        gI = verifier.getHistoricalBlockRootGI(recentSlot, targetSlot);
        assertEq(gI.unwrap(), 0x5c30000015f92);

        targetSlot = verifier.GLOAS_SLOT().dec();
        // historicalSummaries[12].blockRoots[8191]
        gI = verifier.getHistoricalBlockRootGI(recentSlot, targetSlot);
        assertEq(gI.unwrap(), 0x5c30000031fff);

        targetSlot = verifier.GLOAS_SLOT().add(2197);
        // historicalSummaries[13].blockRoots[2197]
        gI = verifier.getHistoricalBlockRootGI(recentSlot, targetSlot);
        assertEq(gI.unwrap(), 0x5c30000034895);
    }

    function test_getHistoricalBlockRootGI_RevertWhen_SummaryCannotExist() public {
        Slot recentSlot;
        Slot targetSlot;

        targetSlot = Slot.wrap(0);
        recentSlot = Slot.wrap(0);
        vm.expectRevert(IBaseVerifier.HistoricalSummaryDoesNotExist.selector);
        verifier.getHistoricalBlockRootGI(recentSlot, targetSlot);

        targetSlot = Slot.wrap(0);
        recentSlot = Slot.wrap(8191);
        vm.expectRevert(IBaseVerifier.HistoricalSummaryDoesNotExist.selector);
        verifier.getHistoricalBlockRootGI(recentSlot, targetSlot);

        targetSlot = Slot.wrap(8191);
        recentSlot = Slot.wrap(8191);
        vm.expectRevert(IBaseVerifier.HistoricalSummaryDoesNotExist.selector);
        verifier.getHistoricalBlockRootGI(recentSlot, targetSlot);

        targetSlot = Slot.wrap(8192);
        recentSlot = Slot.wrap(8191);
        vm.expectRevert(IBaseVerifier.HistoricalSummaryDoesNotExist.selector);
        verifier.getHistoricalBlockRootGI(recentSlot, targetSlot);
    }
}

contract BaseVerifierValidatorBalanceTest is Test, Utilities {
    // @see ../script/ssz_list_uint64.mjs

    BaseVerifierTestable public verifier;
    address public admin;
    Stub public module;

    function setUp() public virtual {
        module = new Stub();
        admin = nextAddress("ADMIN");

        verifier = new BaseVerifierTestable({
            withdrawalCredentials: someBytes32(),
            module: address(module),
            slotsPerEpoch: 32,
            secondsPerSlot: 12,
            firstSupportedSlot: Slot.wrap(8192),
            gloasSlot: Slot.wrap(8192 * 13),
            capellaSlot: Slot.wrap(8192),
            admin: admin
        });
    }

    function test_validatorBalance_Index_0() public view {
        bytes32[] memory proof = new bytes32[](10);

        // prettier-ignore
        {
            proof[0] = 0xb42c5f292b39b0133f66676ca8dcafd4d4533b1ef2752b9e5b56718bd5e40e42;
            proof[1] = 0x0b00000000000000000000000000000000000000000000000000000000000000;
            proof[2] = 0x0000000000000000000000000000000000000000000000000000000000000000;
            proof[3] = 0xf5a5fd42d16a20302798ef6ed309979b43003d2320d9f0e8ea9831a92759fb4b;
            proof[4] = 0xdb56114e00fdd4c1f85c892bf35ac9a89289aaecb1ebd0a96cde606a748b5d71;
            proof[5] = 0xc78009fdf07fc56a11f122370658a353aaa542ed63e44c4bc15ff4cd105ab33c;
            proof[6] = 0x536d98837f2dd165a55d5eeae91485954472d56f246df256bf3cae19352a123c;
            proof[7] = 0x9efde052aa15429fae05bad4d0b1d7c64da64d03d7a1854a588c2cb8430c0d30;
            proof[8] = 0xd88ddfeed400a8755596b21942c1497e114c302e6118290f91e6772976041fa1;
            proof[9] = 0x87eb0ddba57e35f6d286673802a4af5975e22506c7cf4c64bb6be5ee11527f2c;
        }

        uint256 balance = verifier.verifyValidatorBalance({
            validatorIndex: 0,
            balanceNode: 0x93f5317407000000dc7c7a7607000000dd7c7a76070000000aa1b07307000000,
            stateRoot: 0xf31e292224768bd8908f8fc9058c81962324ed9041b285ff0c42ae9bf2cdbc9e,
            stateSlot: verifier.GLOAS_SLOT(),
            proof: proof
        });

        assertEq(balance, 32014202259);
    }

    function test_validatorBalance_Index_1() public view {
        bytes32[] memory proof = new bytes32[](10);

        // prettier-ignore
        {
            proof[0] = 0xb42c5f292b39b0133f66676ca8dcafd4d4533b1ef2752b9e5b56718bd5e40e42;
            proof[1] = 0x0b00000000000000000000000000000000000000000000000000000000000000;
            proof[2] = 0x0000000000000000000000000000000000000000000000000000000000000000;
            proof[3] = 0xf5a5fd42d16a20302798ef6ed309979b43003d2320d9f0e8ea9831a92759fb4b;
            proof[4] = 0xdb56114e00fdd4c1f85c892bf35ac9a89289aaecb1ebd0a96cde606a748b5d71;
            proof[5] = 0xc78009fdf07fc56a11f122370658a353aaa542ed63e44c4bc15ff4cd105ab33c;
            proof[6] = 0x536d98837f2dd165a55d5eeae91485954472d56f246df256bf3cae19352a123c;
            proof[7] = 0x9efde052aa15429fae05bad4d0b1d7c64da64d03d7a1854a588c2cb8430c0d30;
            proof[8] = 0xd88ddfeed400a8755596b21942c1497e114c302e6118290f91e6772976041fa1;
            proof[9] = 0x87eb0ddba57e35f6d286673802a4af5975e22506c7cf4c64bb6be5ee11527f2c;
        }

        uint256 balance = verifier.verifyValidatorBalance({
            validatorIndex: 1,
            balanceNode: 0x93f5317407000000dc7c7a7607000000dd7c7a76070000000aa1b07307000000,
            stateRoot: 0xf31e292224768bd8908f8fc9058c81962324ed9041b285ff0c42ae9bf2cdbc9e,
            stateSlot: verifier.GLOAS_SLOT(),
            proof: proof
        });

        assertEq(balance, 32052509916);
    }

    function test_validatorBalance_Index_7() public view {
        bytes32[] memory proof = new bytes32[](13);

        // prettier-ignore
        {
            proof[0] = 0x0a51b073070000001cb8b07307000000ffffffffffffffff0000000000000000;
            proof[1] = 0xf5a5fd42d16a20302798ef6ed309979b43003d2320d9f0e8ea9831a92759fb4b;
            proof[2] = 0x0000000000000000000000000000000000000000000000000000000000000000;
            proof[3] = 0x93f5317407000000dc7c7a7607000000dd7c7a76070000000aa1b07307000000;
            proof[4] = 0x0b00000000000000000000000000000000000000000000000000000000000000;
            proof[5] = 0x0000000000000000000000000000000000000000000000000000000000000000;
            proof[6] = 0xf5a5fd42d16a20302798ef6ed309979b43003d2320d9f0e8ea9831a92759fb4b;
            proof[7] = 0xdb56114e00fdd4c1f85c892bf35ac9a89289aaecb1ebd0a96cde606a748b5d71;
            proof[8] = 0xc78009fdf07fc56a11f122370658a353aaa542ed63e44c4bc15ff4cd105ab33c;
            proof[9] = 0x536d98837f2dd165a55d5eeae91485954472d56f246df256bf3cae19352a123c;
            proof[10] = 0x9efde052aa15429fae05bad4d0b1d7c64da64d03d7a1854a588c2cb8430c0d30;
            proof[11] = 0xd88ddfeed400a8755596b21942c1497e114c302e6118290f91e6772976041fa1;
            proof[12] = 0x87eb0ddba57e35f6d286673802a4af5975e22506c7cf4c64bb6be5ee11527f2c;
        }

        uint256 balance = verifier.verifyValidatorBalance({
            validatorIndex: 7,
            balanceNode: 0xe39ab07307000000000000000000000000000000000000002120b07307000000,
            stateRoot: 0xf31e292224768bd8908f8fc9058c81962324ed9041b285ff0c42ae9bf2cdbc9e,
            stateSlot: verifier.GLOAS_SLOT(),
            proof: proof
        });

        assertEq(balance, 32005693473);
    }

    function test_validatorBalance_ZeroBalance() public view {
        bytes32[] memory proof = new bytes32[](13);

        // prettier-ignore
        {
            proof[0] = 0x0a51b073070000001cb8b07307000000ffffffffffffffff0000000000000000;
            proof[1] = 0xf5a5fd42d16a20302798ef6ed309979b43003d2320d9f0e8ea9831a92759fb4b;
            proof[2] = 0x0000000000000000000000000000000000000000000000000000000000000000;
            proof[3] = 0x93f5317407000000dc7c7a7607000000dd7c7a76070000000aa1b07307000000;
            proof[4] = 0x0b00000000000000000000000000000000000000000000000000000000000000;
            proof[5] = 0x0000000000000000000000000000000000000000000000000000000000000000;
            proof[6] = 0xf5a5fd42d16a20302798ef6ed309979b43003d2320d9f0e8ea9831a92759fb4b;
            proof[7] = 0xdb56114e00fdd4c1f85c892bf35ac9a89289aaecb1ebd0a96cde606a748b5d71;
            proof[8] = 0xc78009fdf07fc56a11f122370658a353aaa542ed63e44c4bc15ff4cd105ab33c;
            proof[9] = 0x536d98837f2dd165a55d5eeae91485954472d56f246df256bf3cae19352a123c;
            proof[10] = 0x9efde052aa15429fae05bad4d0b1d7c64da64d03d7a1854a588c2cb8430c0d30;
            proof[11] = 0xd88ddfeed400a8755596b21942c1497e114c302e6118290f91e6772976041fa1;
            proof[12] = 0x87eb0ddba57e35f6d286673802a4af5975e22506c7cf4c64bb6be5ee11527f2c;
        }

        uint256 balance = verifier.verifyValidatorBalance({
            validatorIndex: 5,
            balanceNode: 0xe39ab07307000000000000000000000000000000000000002120b07307000000,
            stateRoot: 0xf31e292224768bd8908f8fc9058c81962324ed9041b285ff0c42ae9bf2cdbc9e,
            stateSlot: verifier.GLOAS_SLOT(),
            proof: proof
        });

        assertEq(balance, 0);
    }

    function test_validatorBalance_MaxBalance() public view {
        bytes32[] memory proof = new bytes32[](13);

        // prettier-ignore
        {
            proof[0] = 0xe39ab07307000000000000000000000000000000000000002120b07307000000;
            proof[1] = 0xf5a5fd42d16a20302798ef6ed309979b43003d2320d9f0e8ea9831a92759fb4b;
            proof[2] = 0x0000000000000000000000000000000000000000000000000000000000000000;
            proof[3] = 0x93f5317407000000dc7c7a7607000000dd7c7a76070000000aa1b07307000000;
            proof[4] = 0x0b00000000000000000000000000000000000000000000000000000000000000;
            proof[5] = 0x0000000000000000000000000000000000000000000000000000000000000000;
            proof[6] = 0xf5a5fd42d16a20302798ef6ed309979b43003d2320d9f0e8ea9831a92759fb4b;
            proof[7] = 0xdb56114e00fdd4c1f85c892bf35ac9a89289aaecb1ebd0a96cde606a748b5d71;
            proof[8] = 0xc78009fdf07fc56a11f122370658a353aaa542ed63e44c4bc15ff4cd105ab33c;
            proof[9] = 0x536d98837f2dd165a55d5eeae91485954472d56f246df256bf3cae19352a123c;
            proof[10] = 0x9efde052aa15429fae05bad4d0b1d7c64da64d03d7a1854a588c2cb8430c0d30;
            proof[11] = 0xd88ddfeed400a8755596b21942c1497e114c302e6118290f91e6772976041fa1;
            proof[12] = 0x87eb0ddba57e35f6d286673802a4af5975e22506c7cf4c64bb6be5ee11527f2c;
        }

        uint256 balance = verifier.verifyValidatorBalance({
            validatorIndex: 10,
            balanceNode: 0x0a51b073070000001cb8b07307000000ffffffffffffffff0000000000000000,
            stateRoot: 0xf31e292224768bd8908f8fc9058c81962324ed9041b285ff0c42ae9bf2cdbc9e,
            stateSlot: verifier.GLOAS_SLOT(),
            proof: proof
        });

        assertEq(balance, type(uint64).max);
    }

    function test_validatorBalance_NodeInfo_Balance() public {
        uint256 balance;

        for (uint256 i = 0; i < 4; ++i) {
            (, balance) = verifier.getValidatorBalanceNodeInfo(
                0x0000000000000000000000000000000000000000000000000000000000000000,
                0,
                verifier.GLOAS_SLOT()
            );
            assertEq(balance, 0);
        }

        (, balance) = verifier.getValidatorBalanceNodeInfo(
            0x1112131415161718ffffffffffffffffffffffffffffffffffffffffffffffff,
            0,
            verifier.GLOAS_SLOT()
        );
        assertEq(balance, 0x1817161514131211);

        (, balance) = verifier.getValidatorBalanceNodeInfo(
            0xffffffffffffffff1112131415161718ffffffffffffffffffffffffffffffff,
            1,
            verifier.GLOAS_SLOT()
        );
        assertEq(balance, 0x1817161514131211);

        (, balance) = verifier.getValidatorBalanceNodeInfo(
            0xffffffffffffffffffffffffffffffff1112131415161718ffffffffffffffff,
            2,
            verifier.GLOAS_SLOT()
        );
        assertEq(balance, 0x1817161514131211);

        (, balance) = verifier.getValidatorBalanceNodeInfo(
            0xffffffffffffffffffffffffffffffffffffffffffffffff1112131415161718,
            3,
            verifier.GLOAS_SLOT()
        );
        assertEq(balance, 0x1817161514131211);

        (, balance) = verifier.getValidatorBalanceNodeInfo(
            0x1112131415161718ffffffffffffffffffffffffffffffffffffffffffffffff,
            4,
            verifier.GLOAS_SLOT()
        );
        assertEq(balance, 0x1817161514131211);
    }
}

contract BaseVerifierParentBlockRootTest is Test, Utilities {
    BaseVerifierTestable public verifier;
    address public admin;
    Stub public module;

    // @see https://github.com/ethereum/EIPs/blob/master/EIPS/eip-4788.md
    // The code is obtained via `cast code 0x000F3df6D732807Ef1319fB7B8bB8522d0Beac02`
    bytes internal BEACON_ROOTS_CODE =
        hex"3373fffffffffffffffffffffffffffffffffffffffe14604d57602036146024575f5ffd5b5f35801560495762001fff810690815414603c575f5ffd5b62001fff01545f5260205ff35b5f5ffd5b62001fff42064281555f359062001fff015500";
    address internal SYSTEM_ADDRESS = 0xffffFFFfFFffffffffffffffFfFFFfffFFFfFFfE;

    function setUp() public virtual {
        module = new Stub();
        admin = nextAddress("ADMIN");

        verifier = new BaseVerifierTestable({
            withdrawalCredentials: someBytes32(),
            module: address(module),
            slotsPerEpoch: 32,
            secondsPerSlot: 12,
            firstSupportedSlot: Slot.wrap(8192),
            gloasSlot: Slot.wrap(8192 * 13),
            capellaSlot: Slot.wrap(8192),
            admin: admin
        });
    }

    function testFuzz_getParentBlockRoot_HappyPath(bytes32 expected, uint64 ts) public {
        vm.assume(ts > 0); // The EIP-4788 reverts with 0 as an input.

        vm.etch(verifier.BEACON_ROOTS(), BEACON_ROOTS_CODE);

        // Sets the block root for the timestamp.
        {
            vm.startPrank(SYSTEM_ADDRESS);
            vm.warp(ts);
            (bool success, ) = verifier.BEACON_ROOTS().call(abi.encode(expected));
            assertTrue(success);
            vm.stopPrank();
        }

        bytes32 actual = verifier.getParentBlockRoot(ts);
        assertEq(actual, expected);
    }

    function test_getParentBlockRoot_RevertWhen_NoCodeAt4788Contract() public {
        vm.etch(verifier.BEACON_ROOTS(), hex"");
        vm.expectRevert(IBaseVerifier.RootNotFound.selector);
        verifier.getParentBlockRoot(42);
    }

    function test_getParentBlockRoot_RevertWhen_4788ContractReverts() public {
        vm.etch(verifier.BEACON_ROOTS(), hex"5F5FFD"); // revert(0,0)
        vm.expectRevert(IBaseVerifier.RootNotFound.selector);
        verifier.getParentBlockRoot(42);
    }

    function test_getParentBlockRoot_RevertWhen_RootNotFound() public {
        vm.etch(verifier.BEACON_ROOTS(), BEACON_ROOTS_CODE);
        vm.expectRevert(IBaseVerifier.RootNotFound.selector);
        verifier.getParentBlockRoot(42);
    }
}
