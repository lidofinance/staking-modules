// SPDX-FileCopyrightText: 2026 Lido <info@lido.fi>
// SPDX-License-Identifier: GPL-3.0
pragma solidity 0.8.33;

import { Test } from "forge-std/Test.sol";

import { PausableUntil } from "src/lib/utils/PausableUntil.sol";
import { BaseVerifier } from "src/abstract/BaseVerifier.sol";
import { CuratedVerifier } from "src/CuratedVerifier.sol";
import { Slot } from "src/lib/Types.sol";
import { SSZ } from "src/lib/SSZ.sol";
import { ValidatorBalanceLimits } from "src/lib/ValidatorBalanceLimits.sol";
import { WCType, toWC } from "script/utils/WithdrawalCredentials.sol";

import { IBaseVerifier } from "src/interfaces/IBaseVerifier.sol";
import { ICuratedVerifier } from "src/interfaces/ICuratedVerifier.sol";
import { ICuratedModule } from "src/interfaces/ICuratedModule.sol";
import { IBaseModule, WithdrawnValidatorInfo } from "src/interfaces/IBaseModule.sol";

import { Utilities } from "test/helpers/Utilities.sol";
import { Stub } from "test/helpers/mocks/Stub.sol";

import { BaseVerifierTestBase, BaseVerifierConstructorTest, BaseVerifierPauseTest, BaseVerifierSlashingTest, BaseVerifierExitProofTest, BaseVerifierBalanceProofTest, dec, inc } from "./BaseVerifier.t.sol";

using { dec, inc } for Slot;

/// @dev Runs the `BaseVerifier` suites against `CuratedVerifier`.
abstract contract CuratedVerifierDeployer is BaseVerifierTestBase {
    function _newVerifier(
        bytes32 withdrawalCredentials,
        address moduleAddress,
        uint64 slotsPerEpoch,
        uint64 secondsPerSlot,
        Slot firstSupportedSlot,
        Slot gloasSlot,
        Slot capellaSlot,
        address adminAddress
    ) internal override returns (BaseVerifier) {
        return
            new CuratedVerifier({
                withdrawalCredentials: withdrawalCredentials,
                module: moduleAddress,
                slotsPerEpoch: slotsPerEpoch,
                secondsPerSlot: secondsPerSlot,
                firstSupportedSlot: firstSupportedSlot,
                gloasSlot: gloasSlot,
                capellaSlot: capellaSlot,
                admin: adminAddress
            });
    }
}

contract CuratedVerifierConstructorTest is BaseVerifierConstructorTest, CuratedVerifierDeployer {}

contract CuratedVerifierPauseTest is BaseVerifierPauseTest, CuratedVerifierDeployer {}

contract CuratedVerifierSlashingTest is BaseVerifierSlashingTest, CuratedVerifierDeployer {}

contract CuratedVerifierExitProofTest is BaseVerifierExitProofTest, CuratedVerifierDeployer {}

contract CuratedVerifierBalanceProofTest is BaseVerifierBalanceProofTest, CuratedVerifierDeployer {
    function test_processBalanceProof_HappyPath() public {
        IBaseVerifier.ValidatorWitness memory validator = fixture.data.validator;
        bytes memory sync = abi.encodeCall(
            ICuratedModule.syncValidatorBalance,
            (
                validator.nodeOperatorId,
                validator.keyIndex,
                FIXTURE_BALANCE,
                fixture.data.balanceBlock.header.slot.unwrap()
            )
        );
        vm.mockCall(address(module), sync, "");
        vm.expectCall(address(module), sync);

        verifier.processBalanceProof(fixture.data);
    }

    function test_processBalanceProof_HappyPath_ForkBeforeGloas() public {
        _setUpForkBeforeGloas();
        test_processBalanceProof_HappyPath();
    }

    function test_processBalanceProof_HappyPath_ForkAtGloas() public {
        _setUpForkAtGloas();
        test_processBalanceProof_HappyPath();
    }
}

// The withdrawal address used by the fixtures.
address constant FIXTURE_WITHDRAWAL_ADDRESS = 0xb3E29C46Ee1745724417C0C51Eb2351A1C01cF36;

abstract contract CuratedVerifierTestBase is Test, Utilities {
    CuratedVerifier public verifier;
    Stub public module;
    address public admin;

    function _deployVerifier(bytes32 withdrawalCredentials, Slot firstSupportedSlot, Slot gloasSlot) internal {
        verifier = new CuratedVerifier({
            withdrawalCredentials: withdrawalCredentials,
            module: address(module),
            slotsPerEpoch: 32,
            secondsPerSlot: 12,
            firstSupportedSlot: firstSupportedSlot,
            gloasSlot: gloasSlot,
            capellaSlot: Slot.wrap(0),
            admin: admin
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

contract CuratedVerifierWithdrawnTest is CuratedVerifierTestBase {
    // Positions of the validators in the fixture state, see `test/fixtures/CuratedVerifier/withdrawn.mjs`.
    uint256 internal constant EXITED_VALIDATOR = 0;
    uint256 internal constant CONSOLIDATED_VALIDATOR = 1;
    uint256 internal constant AT_WITHDRAWABLE_EPOCH_VALIDATOR = 2;

    struct Fixture {
        bytes32 blockRoot;
        ICuratedVerifier.ProcessWithdrawnInput data;
    }

    Fixture internal fixture;

    function setUp() public {
        _loadFixture("gloas", EXITED_VALIDATOR);

        module = new Stub();
        admin = nextAddress("ADMIN");

        Slot slot = fixture.data.recentBlock.header.slot;
        _deployVerifier(toWC(FIXTURE_WITHDRAWAL_ADDRESS, WCType.Compounding), slot, slot);

        _setMocks();
    }

    function test_processWithdrawnProof_HappyPath() public {
        vm.expectCall(
            address(module),
            abi.encodeCall(IBaseModule.reportRegularWithdrawnValidator, (_expectedWithdrawal()))
        );

        verifier.processWithdrawnProof(fixture.data);
    }

    function test_processWithdrawnProof_HappyPath_ConsolidatedValidator() public {
        _loadFixture("gloas", CONSOLIDATED_VALIDATOR);
        _setMocks();

        test_processWithdrawnProof_HappyPath();
    }

    function test_processWithdrawnProof_HappyPath_AtWithdrawableEpoch() public {
        _loadFixture("gloas", AT_WITHDRAWABLE_EPOCH_VALIDATOR);
        _setMocks();

        assertEq(
            fixture.data.validator.object.withdrawableEpoch,
            fixture.data.recentBlock.header.slot.unwrap() / 32,
            "Validator should reach the withdrawable epoch at the epoch of the state"
        );

        test_processWithdrawnProof_HappyPath();
    }

    function test_processWithdrawnProof_HappyPath_ForkBeforeGloas() public {
        _loadFixture("electra", EXITED_VALIDATOR);
        _setMocks();

        Slot slot = fixture.data.recentBlock.header.slot;
        _deployVerifier(toWC(FIXTURE_WITHDRAWAL_ADDRESS, WCType.Compounding), slot, slot.inc());

        test_processWithdrawnProof_HappyPath();
    }

    function test_processWithdrawnProof_HappyPath_ForkAtGloas() public {
        Slot slot = fixture.data.recentBlock.header.slot;
        _deployVerifier(toWC(FIXTURE_WITHDRAWAL_ADDRESS, WCType.Compounding), slot.dec(), slot);

        test_processWithdrawnProof_HappyPath();
    }

    function test_processWithdrawnProof_HappyPath_ForkAfterGloas() public {
        Slot slot = fixture.data.recentBlock.header.slot;
        _deployVerifier(toWC(FIXTURE_WITHDRAWAL_ADDRESS, WCType.Compounding), slot.dec(), slot.dec());

        test_processWithdrawnProof_HappyPath();
    }

    function test_processWithdrawnProof_RevertWhen_RecentBlockSlotUnsupported() public {
        fixture.data.recentBlock.header.slot = verifier.FIRST_SUPPORTED_SLOT().dec();

        vm.expectRevert(
            abi.encodeWithSelector(IBaseVerifier.UnsupportedSlot.selector, fixture.data.recentBlock.header.slot)
        );
        verifier.processWithdrawnProof(fixture.data);
    }

    function test_processWithdrawnProof_RevertWhen_InvalidBlockHeader() public {
        vm.mockCall(
            verifier.BEACON_ROOTS(),
            abi.encode(fixture.data.recentBlock.rootsTimestamp),
            abi.encode(someBytes32())
        );

        vm.expectRevert(IBaseVerifier.InvalidBlockHeader.selector);
        verifier.processWithdrawnProof(fixture.data);
    }

    function test_processWithdrawnProof_RevertWhen_RootNotFound() public {
        vm.mockCallRevert(verifier.BEACON_ROOTS(), abi.encode(fixture.data.recentBlock.rootsTimestamp), "");

        vm.expectRevert(IBaseVerifier.RootNotFound.selector);
        verifier.processWithdrawnProof(fixture.data);
    }

    function test_processWithdrawnProof_RevertWhen_InvalidWithdrawalCredentials() public {
        fixture.data.validator.object.withdrawalCredentials = someBytes32();

        vm.expectRevert(IBaseVerifier.InvalidWithdrawalCredentials.selector);
        verifier.processWithdrawnProof(fixture.data);
    }

    function test_processWithdrawnProof_RevertWhen_InvalidWithdrawalCredentials_Eth1() public {
        fixture.data.validator.object.withdrawalCredentials = toWC(FIXTURE_WITHDRAWAL_ADDRESS, WCType.Eth1);

        vm.expectRevert(IBaseVerifier.InvalidWithdrawalCredentials.selector);
        verifier.processWithdrawnProof(fixture.data);
    }

    function test_processWithdrawnProof_RevertWhen_ValidatorIsSlashed() public {
        fixture.data.validator.object.slashed = true;

        vm.expectRevert(IBaseVerifier.ValidatorIsSlashed.selector);
        verifier.processWithdrawnProof(fixture.data);
    }

    function test_processWithdrawnProof_RevertWhen_ValidatorIsNotWithdrawable() public {
        fixture.data.validator.object.withdrawableEpoch = fixture.data.recentBlock.header.slot.unwrap() / 32 + 1;

        vm.expectRevert(IBaseVerifier.ValidatorIsNotWithdrawable.selector);
        verifier.processWithdrawnProof(fixture.data);
    }

    function test_processWithdrawnProof_RevertWhen_ValidatorIsNotExiting() public {
        fixture.data.validator.object.exitEpoch = type(uint64).max;
        fixture.data.validator.object.withdrawableEpoch = type(uint64).max;

        vm.expectRevert(IBaseVerifier.ValidatorIsNotWithdrawable.selector);
        verifier.processWithdrawnProof(fixture.data);
    }

    function test_processWithdrawnProof_RevertWhen_InvalidPublicKey() public {
        vm.mockCall(
            address(module),
            abi.encodeWithSelector(
                IBaseModule.getSigningKeys.selector,
                fixture.data.validator.nodeOperatorId,
                fixture.data.validator.keyIndex
            ),
            abi.encode(hex"deadbeef")
        );

        vm.expectRevert(IBaseVerifier.InvalidPublicKey.selector);
        verifier.processWithdrawnProof(fixture.data);
    }

    function test_processWithdrawnProof_RevertWhen_InvalidValidatorObject() public {
        fixture.data.validator.object.effectiveBalance += 1;

        vm.expectRevert(SSZ.InvalidProof.selector);
        verifier.processWithdrawnProof(fixture.data);
    }

    function test_processWithdrawnProof_RevertWhen_InvalidValidatorIndex() public {
        fixture.data.validator.index += 1;

        vm.expectRevert(SSZ.InvalidProof.selector);
        verifier.processWithdrawnProof(fixture.data);
    }

    function test_processWithdrawnProof_RevertWhen_PreGloasProofAfterGloas() public {
        _loadFixture("electra", EXITED_VALIDATOR);
        _setMocks();

        // The Electra validators list proof is longer than the Gloas progressive list one.
        vm.expectRevert(SSZ.BranchHasExtraItem.selector);
        verifier.processWithdrawnProof(fixture.data);
    }

    function test_processWithdrawnProof_RevertWhen_Paused() public {
        _pause();

        vm.expectRevert(PausableUntil.ResumedExpected.selector);
        verifier.processWithdrawnProof(fixture.data);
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

        vm.mockCall(address(module), abi.encodeWithSelector(IBaseModule.reportRegularWithdrawnValidator.selector), "");
    }

    function _loadFixture(string memory fork, uint256 validator) internal {
        string[] memory cmd = new string[](5);
        cmd[0] = "node";
        cmd[1] = "--no-warnings";
        cmd[2] = "test/fixtures/CuratedVerifier/withdrawn.mjs";
        cmd[3] = fork;
        cmd[4] = vm.toString(validator);
        fixture = abi.decode(vm.ffi(cmd), (Fixture));
    }

    function _expectedWithdrawal() internal view returns (WithdrawnValidatorInfo memory) {
        return
            WithdrawnValidatorInfo({
                nodeOperatorId: fixture.data.validator.nodeOperatorId,
                keyIndex: fixture.data.validator.keyIndex,
                exitBalance: 0
            });
    }

    function ffi_interface(Fixture memory) external {}
}

contract CuratedVerifierPartialWithdrawalBase is CuratedVerifierTestBase {
    // The balance of the validator in the fixture state after the withdrawal.
    uint256 internal constant BALANCE_GWEI = 100e9;

    struct Fixture {
        bytes32 blockRoot;
        ICuratedVerifier.ProcessPartialWithdrawalInput data;
    }

    Fixture internal fixture;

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
        vm.mockCall(address(module), abi.encodeWithSelector(ICuratedModule.reportPartialWithdrawal.selector), "");
    }

    function _expectReport(uint256 balanceGwei) internal {
        vm.expectCall(
            address(module),
            abi.encodeCall(
                ICuratedModule.reportPartialWithdrawal,
                (
                    fixture.data.validator.nodeOperatorId,
                    fixture.data.validator.keyIndex,
                    fixture.data.withdrawal.object.index,
                    fixture.data.withdrawalBlock.header.slot.unwrap(),
                    balanceGwei * 1 gwei,
                    fixture.data.recentBlock.header.slot.unwrap()
                )
            )
        );
    }

    function _loadFixture(
        string memory variant,
        string memory fork,
        string memory recentFork,
        uint256 balanceGwei
    ) internal {
        string[] memory cmd = new string[](7);
        cmd[0] = "node";
        cmd[1] = "--no-warnings";
        cmd[2] = "test/fixtures/CuratedVerifier/partial_withdrawal.mjs";
        cmd[3] = variant;
        cmd[4] = fork;
        cmd[5] = recentFork;
        cmd[6] = vm.toString(balanceGwei);
        fixture = abi.decode(vm.ffi(cmd), (Fixture));
    }

    function _loadFixture(
        string memory variant,
        string memory fork,
        string memory recentFork,
        uint256 balanceGwei,
        uint256 withdrawalOffset,
        uint256 withdrawalValidatorIndex
    ) internal {
        string[] memory cmd = new string[](9);
        cmd[0] = "node";
        cmd[1] = "--no-warnings";
        cmd[2] = "test/fixtures/CuratedVerifier/partial_withdrawal.mjs";
        cmd[3] = variant;
        cmd[4] = fork;
        cmd[5] = recentFork;
        cmd[6] = vm.toString(balanceGwei);
        cmd[7] = vm.toString(withdrawalOffset);
        cmd[8] = vm.toString(withdrawalValidatorIndex);
        fixture = abi.decode(vm.ffi(cmd), (Fixture));
    }

    function ffi_interface(Fixture memory) external {}
}

contract CuratedVerifierPartialWithdrawalTest is CuratedVerifierPartialWithdrawalBase {
    function setUp() public {
        _loadFixture("recent", "gloas", "gloas", BALANCE_GWEI);

        module = new Stub();
        admin = nextAddress("ADMIN");

        Slot slot = fixture.data.withdrawalBlock.header.slot;
        _deployVerifier(toWC(FIXTURE_WITHDRAWAL_ADDRESS, WCType.Compounding), slot, slot);

        _setMocks();
    }

    function test_processPartialWithdrawalProof_HappyPath() public {
        _expectReport(BALANCE_GWEI);

        verifier.processPartialWithdrawalProof(fixture.data);
    }

    function test_processPartialWithdrawalProof_HappyPath_ForkBeforeGloas() public {
        _loadFixture("recent", "electra", "electra", BALANCE_GWEI);
        _deployVerifier(
            toWC(FIXTURE_WITHDRAWAL_ADDRESS, WCType.Compounding),
            fixture.data.withdrawalBlock.header.slot,
            fixture.data.recentBlock.header.slot.inc()
        );
        _setMocks();

        test_processPartialWithdrawalProof_HappyPath();
    }

    function test_processPartialWithdrawalProof_HappyPath_WithdrawalBlockBeforeGloas() public {
        // The withdrawal state is an Electra one, while the recent state is a Gloas one.
        _loadFixture("recent", "electra", "gloas", BALANCE_GWEI);
        _deployVerifier(
            toWC(FIXTURE_WITHDRAWAL_ADDRESS, WCType.Compounding),
            fixture.data.withdrawalBlock.header.slot,
            fixture.data.recentBlock.header.slot
        );
        _setMocks();

        test_processPartialWithdrawalProof_HappyPath();
    }

    function test_processPartialWithdrawalProof_HappyPath_WithdrawalAtFirstOffset() public {
        _loadFixture("recent", "gloas", "gloas", BALANCE_GWEI, 0, fixture.data.validator.index);
        _setMocks();

        assertEq(fixture.data.withdrawal.offset, 0);

        test_processPartialWithdrawalProof_HappyPath();
    }

    function test_processPartialWithdrawalProof_HappyPath_BalanceBelowMaxEffectiveBalance() public {
        uint256 balanceGwei = ValidatorBalanceLimits.MAX_EFFECTIVE_BALANCE / 1 gwei - 1;
        _loadFixture("recent", "gloas", "gloas", balanceGwei);
        _setMocks();

        _expectReport(balanceGwei);

        verifier.processPartialWithdrawalProof(fixture.data);
    }

    function test_processPartialWithdrawalProof_RevertWhen_UnsupportedSlot_WithdrawalBlock() public {
        fixture.data.withdrawalBlock.header.slot = verifier.FIRST_SUPPORTED_SLOT().dec();

        vm.expectRevert(
            abi.encodeWithSelector(IBaseVerifier.UnsupportedSlot.selector, fixture.data.withdrawalBlock.header.slot)
        );
        verifier.processPartialWithdrawalProof(fixture.data);
    }

    function test_processPartialWithdrawalProof_RevertWhen_InvalidBlockHeader() public {
        vm.mockCall(
            verifier.BEACON_ROOTS(),
            abi.encode(fixture.data.recentBlock.rootsTimestamp),
            abi.encode(someBytes32())
        );

        vm.expectRevert(IBaseVerifier.InvalidBlockHeader.selector);
        verifier.processPartialWithdrawalProof(fixture.data);
    }

    function test_processPartialWithdrawalProof_RevertWhen_RootNotFound() public {
        vm.mockCallRevert(verifier.BEACON_ROOTS(), abi.encode(fixture.data.recentBlock.rootsTimestamp), "");

        vm.expectRevert(IBaseVerifier.RootNotFound.selector);
        verifier.processPartialWithdrawalProof(fixture.data);
    }

    function test_processPartialWithdrawalProof_RevertWhen_InvalidWithdrawalBlock() public {
        fixture.data.withdrawalBlock.header.parentRoot = someBytes32();

        vm.expectRevert(SSZ.InvalidProof.selector);
        verifier.processPartialWithdrawalProof(fixture.data);
    }

    function test_processPartialWithdrawalProof_RevertWhen_BlockRootNotInRange() public {
        _deployVerifier(toWC(FIXTURE_WITHDRAWAL_ADDRESS, WCType.Compounding), Slot.wrap(0), Slot.wrap(0));

        fixture.data.withdrawalBlock.header.slot = fixture.data.recentBlock.header.slot;
        vm.expectRevert(IBaseVerifier.BlockRootNotInRange.selector);
        verifier.processPartialWithdrawalProof(fixture.data);

        fixture.data.withdrawalBlock.header.slot = fixture.data.recentBlock.header.slot.inc();
        vm.expectRevert(IBaseVerifier.BlockRootNotInRange.selector);
        verifier.processPartialWithdrawalProof(fixture.data);

        fixture.data.withdrawalBlock.header.slot = Slot.wrap(fixture.data.recentBlock.header.slot.unwrap() - 8192 - 1);
        vm.expectRevert(IBaseVerifier.BlockRootNotInRange.selector);
        verifier.processPartialWithdrawalProof(fixture.data);
    }

    function test_processPartialWithdrawalProof_RevertWhen_InvalidWithdrawalAddress() public {
        fixture.data.withdrawal.object.withdrawalAddress = nextAddress();

        vm.expectRevert(IBaseVerifier.InvalidWithdrawalAddress.selector);
        verifier.processPartialWithdrawalProof(fixture.data);
    }

    function test_processPartialWithdrawalProof_RevertWhen_ValidatorIsSlashed() public {
        fixture.data.validator.object.slashed = true;

        vm.expectRevert(IBaseVerifier.ValidatorIsSlashed.selector);
        verifier.processPartialWithdrawalProof(fixture.data);
    }

    function test_processPartialWithdrawalProof_RevertWhen_InvalidValidatorIndex() public {
        // A validly proven withdrawal of another validator.
        _loadFixture(
            "recent",
            "gloas",
            "gloas",
            BALANCE_GWEI,
            fixture.data.withdrawal.offset,
            fixture.data.validator.index + 1
        );
        _setMocks();

        vm.expectRevert(IBaseVerifier.InvalidValidatorIndex.selector);
        verifier.processPartialWithdrawalProof(fixture.data);
    }

    function test_processPartialWithdrawalProof_RevertWhen_ValidatorIsWithdrawable_AtWithdrawableEpoch() public {
        uint64 recentEpoch = fixture.data.recentBlock.header.slot.unwrap() / 32;
        assertLt(fixture.data.withdrawalBlock.header.slot.unwrap() / 32, recentEpoch);
        fixture.data.validator.object.withdrawableEpoch = recentEpoch;

        vm.expectRevert(IBaseVerifier.ValidatorIsWithdrawable.selector);
        verifier.processPartialWithdrawalProof(fixture.data);
    }

    function test_processPartialWithdrawalProof_RevertWhen_ValidatorIsWithdrawable_AfterWithdrawableEpoch() public {
        fixture.data.validator.object.withdrawableEpoch = fixture.data.recentBlock.header.slot.unwrap() / 32 - 1;

        vm.expectRevert(IBaseVerifier.ValidatorIsWithdrawable.selector);
        verifier.processPartialWithdrawalProof(fixture.data);
    }

    function test_processPartialWithdrawalProof_RevertWhen_InvalidPublicKey() public {
        fixture.data.validator.object.pubkey = hex"deadbeef";

        vm.expectRevert(IBaseVerifier.InvalidPublicKey.selector);
        verifier.processPartialWithdrawalProof(fixture.data);
    }

    function test_processPartialWithdrawalProof_RevertWhen_InvalidValidatorWitness() public {
        fixture.data.validator.object.effectiveBalance += 1;

        vm.expectRevert(SSZ.InvalidProof.selector);
        verifier.processPartialWithdrawalProof(fixture.data);
    }

    function test_processPartialWithdrawalProof_RevertWhen_InvalidWithdrawalWitness() public {
        fixture.data.withdrawal.object.amount += 1;

        vm.expectRevert(SSZ.InvalidProof.selector);
        verifier.processPartialWithdrawalProof(fixture.data);
    }

    function test_processPartialWithdrawalProof_RevertWhen_InvalidBalanceWitness() public {
        fixture.data.balance.node = someBytes32();

        vm.expectRevert(SSZ.InvalidProof.selector);
        verifier.processPartialWithdrawalProof(fixture.data);
    }

    function test_processPartialWithdrawalProof_RevertWhen_NotPartialWithdrawal_BalanceEqualToMaxEffectiveBalance()
        public
    {
        _loadFixture("recent", "gloas", "gloas", ValidatorBalanceLimits.MAX_EFFECTIVE_BALANCE / 1 gwei);
        _setMocks();

        vm.expectRevert(ICuratedVerifier.NotPartialWithdrawal.selector);
        verifier.processPartialWithdrawalProof(fixture.data);
    }

    function test_processPartialWithdrawalProof_RevertWhen_NotPartialWithdrawal_BalanceAboveMaxEffectiveBalance()
        public
    {
        _loadFixture("recent", "gloas", "gloas", ValidatorBalanceLimits.MAX_EFFECTIVE_BALANCE / 1 gwei + 1);
        _setMocks();

        vm.expectRevert(ICuratedVerifier.NotPartialWithdrawal.selector);
        verifier.processPartialWithdrawalProof(fixture.data);
    }

    function test_processPartialWithdrawalProof_RevertWhen_Paused() public {
        _pause();

        vm.expectRevert(PausableUntil.ResumedExpected.selector);
        verifier.processPartialWithdrawalProof(fixture.data);
    }
}

contract CuratedVerifierHistoricalPartialWithdrawalTest is CuratedVerifierPartialWithdrawalBase {
    function setUp() public {
        _loadFixture("historical", "gloas", "gloas", BALANCE_GWEI);

        module = new Stub();
        admin = nextAddress("ADMIN");

        Slot slot = fixture.data.withdrawalBlock.header.slot;
        _deployVerifier(toWC(FIXTURE_WITHDRAWAL_ADDRESS, WCType.Compounding), slot, slot);

        _setMocks();
    }

    function test_processHistoricalPartialWithdrawalProof_HappyPath() public {
        _expectReport(BALANCE_GWEI);

        verifier.processHistoricalPartialWithdrawalProof(fixture.data);
    }

    function test_processHistoricalPartialWithdrawalProof_HappyPath_ForkBeforeGloas() public {
        _loadFixture("historical", "electra", "electra", BALANCE_GWEI);
        _deployVerifier(
            toWC(FIXTURE_WITHDRAWAL_ADDRESS, WCType.Compounding),
            fixture.data.withdrawalBlock.header.slot,
            fixture.data.recentBlock.header.slot.inc()
        );
        _setMocks();

        test_processHistoricalPartialWithdrawalProof_HappyPath();
    }

    function test_processHistoricalPartialWithdrawalProof_HappyPath_WithdrawalBlockBeforeGloas() public {
        // The withdrawal state is an Electra one, while the recent state is a Gloas one.
        _loadFixture("historical", "electra", "gloas", BALANCE_GWEI);
        _deployVerifier(
            toWC(FIXTURE_WITHDRAWAL_ADDRESS, WCType.Compounding),
            fixture.data.withdrawalBlock.header.slot,
            fixture.data.recentBlock.header.slot
        );
        _setMocks();

        test_processHistoricalPartialWithdrawalProof_HappyPath();
    }

    function test_processHistoricalPartialWithdrawalProof_RevertWhen_UnsupportedSlot_RecentBlock() public {
        fixture.data.recentBlock.header.slot = verifier.FIRST_SUPPORTED_SLOT().dec();

        vm.expectRevert(
            abi.encodeWithSelector(IBaseVerifier.UnsupportedSlot.selector, fixture.data.recentBlock.header.slot)
        );
        verifier.processHistoricalPartialWithdrawalProof(fixture.data);
    }

    function test_processHistoricalPartialWithdrawalProof_RevertWhen_UnsupportedSlot_WithdrawalBlock() public {
        fixture.data.withdrawalBlock.header.slot = verifier.FIRST_SUPPORTED_SLOT().dec();

        vm.expectRevert(
            abi.encodeWithSelector(IBaseVerifier.UnsupportedSlot.selector, fixture.data.withdrawalBlock.header.slot)
        );
        verifier.processHistoricalPartialWithdrawalProof(fixture.data);
    }

    function test_processHistoricalPartialWithdrawalProof_RevertWhen_InvalidBlockHeader() public {
        vm.mockCall(
            verifier.BEACON_ROOTS(),
            abi.encode(fixture.data.recentBlock.rootsTimestamp),
            abi.encode(someBytes32())
        );

        vm.expectRevert(IBaseVerifier.InvalidBlockHeader.selector);
        verifier.processHistoricalPartialWithdrawalProof(fixture.data);
    }

    function test_processHistoricalPartialWithdrawalProof_RevertWhen_RootNotFound() public {
        vm.mockCallRevert(verifier.BEACON_ROOTS(), abi.encode(fixture.data.recentBlock.rootsTimestamp), "");

        vm.expectRevert(IBaseVerifier.RootNotFound.selector);
        verifier.processHistoricalPartialWithdrawalProof(fixture.data);
    }

    function test_processHistoricalPartialWithdrawalProof_RevertWhen_InvalidWithdrawalBlock() public {
        fixture.data.withdrawalBlock.header.parentRoot = someBytes32();

        vm.expectRevert(SSZ.InvalidProof.selector);
        verifier.processHistoricalPartialWithdrawalProof(fixture.data);
    }

    function test_processHistoricalPartialWithdrawalProof_RevertWhen_HistoricalSummaryDoesNotExist() public {
        fixture.data.withdrawalBlock.header.slot = fixture.data.recentBlock.header.slot;

        vm.expectRevert(IBaseVerifier.HistoricalSummaryDoesNotExist.selector);
        verifier.processHistoricalPartialWithdrawalProof(fixture.data);
    }

    function test_processHistoricalPartialWithdrawalProof_RevertWhen_Paused() public {
        _pause();

        vm.expectRevert(PausableUntil.ResumedExpected.selector);
        verifier.processHistoricalPartialWithdrawalProof(fixture.data);
    }
}
