// SPDX-FileCopyrightText: 2026 Lido <info@lido.fi>
// SPDX-License-Identifier: GPL-3.0
pragma solidity 0.8.33;

import { Test } from "forge-std/Test.sol";

import { Strings } from "@openzeppelin/contracts/utils/Strings.sol";

import { PausableUntil } from "src/lib/utils/PausableUntil.sol";
import { BaseVerifier } from "src/abstract/BaseVerifier.sol";
import { Verifier } from "src/Verifier.sol";
import { BeaconBlockHeader, Slot } from "src/lib/Types.sol";
import { SSZ } from "src/lib/SSZ.sol";
import { WCType, toWC } from "script/utils/WithdrawalCredentials.sol";

import { IBaseVerifier } from "src/interfaces/IBaseVerifier.sol";
import { IVerifier } from "src/interfaces/IVerifier.sol";
import { IBaseModule, WithdrawnValidatorInfo } from "src/interfaces/IBaseModule.sol";
import { ICSModule } from "src/interfaces/ICSModule.sol";

import { Utilities } from "test/helpers/Utilities.sol";
import { Stub } from "test/helpers/mocks/Stub.sol";

import { BaseVerifierTestBase, BaseVerifierConstructorTest, BaseVerifierPauseTest, BaseVerifierSlashingTest, BaseVerifierExitProofTest, BaseVerifierBalanceProofTest, dec, inc, add } from "./BaseVerifier.t.sol";

using { dec, inc, add } for Slot;

uint256 constant MIN_WITHDRAWAL_RATIO = 9000;

/// @dev Runs the `BaseVerifier` suites against `Verifier`.
abstract contract VerifierDeployer is BaseVerifierTestBase {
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
            new Verifier({
                withdrawalCredentials: withdrawalCredentials,
                module: moduleAddress,
                slotsPerEpoch: slotsPerEpoch,
                secondsPerSlot: secondsPerSlot,
                firstSupportedSlot: firstSupportedSlot,
                gloasSlot: gloasSlot,
                capellaSlot: capellaSlot,
                minWithdrawalRatio: MIN_WITHDRAWAL_RATIO,
                admin: adminAddress
            });
    }
}

contract VerifierConstructorTest is BaseVerifierConstructorTest, VerifierDeployer {
    function test_constructor_MinWithdrawalRatio() public {
        verifier = _newVerifier(someBytes32(), address(module), 32, 12, FIRST_SLOT, FIRST_SLOT, Slot.wrap(8192), admin);

        assertEq(Verifier(address(verifier)).MIN_WITHDRAWAL_RATIO(), MIN_WITHDRAWAL_RATIO);
    }

    function test_constructor_RevertWhen_InvalidMinWithdrawalRatio_Zero() public {
        vm.expectRevert(IVerifier.InvalidMinWithdrawalRatio.selector);
        _newVerifierWithRatio(0);
    }

    function test_constructor_RevertWhen_InvalidMinWithdrawalRatio_AboveMax() public {
        vm.expectRevert(IVerifier.InvalidMinWithdrawalRatio.selector);
        _newVerifierWithRatio(10_001);
    }

    function _newVerifierWithRatio(uint256 minWithdrawalRatio) internal returns (Verifier) {
        return
            new Verifier({
                withdrawalCredentials: someBytes32(),
                module: address(module),
                slotsPerEpoch: 32,
                secondsPerSlot: 12,
                firstSupportedSlot: FIRST_SLOT,
                gloasSlot: FIRST_SLOT,
                capellaSlot: Slot.wrap(8192),
                minWithdrawalRatio: minWithdrawalRatio,
                admin: admin
            });
    }
}

contract VerifierPauseTest is BaseVerifierPauseTest, VerifierDeployer {
    function test_processWithdrawalProof_RevertWhen_Paused() public {
        _pause();

        IVerifier.ProcessWithdrawalInput memory emptyInput;
        vm.expectRevert(PausableUntil.ResumedExpected.selector);
        Verifier(address(verifier)).processWithdrawalProof(emptyInput);
    }

    function test_processHistoricalWithdrawalProof_RevertWhen_Paused() public {
        _pause();

        IVerifier.ProcessWithdrawalInput memory emptyInput;
        vm.expectRevert(PausableUntil.ResumedExpected.selector);
        Verifier(address(verifier)).processHistoricalWithdrawalProof(emptyInput);
    }

    function test_processHistoricalBalanceProof_RevertWhen_Paused() public {
        _pause();

        IVerifier.ProcessHistoricalBalanceProofInput memory emptyInput;
        vm.expectRevert(PausableUntil.ResumedExpected.selector);
        Verifier(address(verifier)).processHistoricalBalanceProof(emptyInput);
    }
}

contract VerifierSlashingTest is BaseVerifierSlashingTest, VerifierDeployer {}

contract VerifierExitProofTest is BaseVerifierExitProofTest, VerifierDeployer {}

contract VerifierBalanceProofTest is BaseVerifierBalanceProofTest, VerifierDeployer {
    function test_processBalanceProof_HappyPath() public {
        IBaseVerifier.ValidatorWitness memory validator = fixture.data.validator;
        bytes memory report = abi.encodeCall(
            ICSModule.reportValidatorBalance,
            (validator.nodeOperatorId, validator.keyIndex, FIXTURE_BALANCE)
        );
        vm.mockCall(address(module), report, "");
        vm.expectCall(address(module), report);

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

abstract contract VerifierTestBase is Test, Utilities {
    Verifier public verifier;
    Stub public module;
    address public admin;

    bytes32 public pauseRole;
    bytes32 public resumeRole;
}

contract VerifierWithdrawalTest is VerifierTestBase {
    using SSZ for BeaconBlockHeader;

    using Strings for uint8;
    using Strings for uint256;

    struct Fixture {
        bytes32 blockRoot;
        IVerifier.ProcessWithdrawalInput data;
    }

    Fixture internal fixture;

    function setUp() public {
        _loadFixture({ fork: "electra", offset: 11, amountGwei: 32e9 });

        module = new Stub();
        admin = nextAddress("ADMIN");

        verifier = new Verifier({
            withdrawalCredentials: fixture.data.validator.object.withdrawalCredentials,
            module: address(module),
            slotsPerEpoch: 32,
            secondsPerSlot: 12,
            firstSupportedSlot: fixture.data.withdrawalBlock.header.slot.dec(),
            // The fixture is an Electra one, so both the withdrawal and the recent block must route through the
            // pre-Gloas branch. The Gloas branch is exercised by the `_Fork*Gloas` tests below.
            gloasSlot: fixture.data.recentBlock.header.slot.inc(),
            capellaSlot: Slot.wrap(0),
            minWithdrawalRatio: MIN_WITHDRAWAL_RATIO,
            admin: admin
        });

        pauseRole = verifier.PAUSE_ROLE();
        resumeRole = verifier.RESUME_ROLE();

        vm.startPrank(admin);
        verifier.grantRole(pauseRole, admin);
        verifier.grantRole(resumeRole, admin);
        vm.stopPrank();

        _setMocks();
    }

    function test_processWithdrawalProof_RevertWhen_UnsupportedSlot_WithdrawalBlock() public {
        fixture.data.withdrawalBlock.header.slot = verifier.FIRST_SUPPORTED_SLOT().dec();

        vm.expectRevert(
            abi.encodeWithSelector(IBaseVerifier.UnsupportedSlot.selector, fixture.data.withdrawalBlock.header.slot)
        );
        verifier.processWithdrawalProof(fixture.data);
    }

    function test_processWithdrawalProof_RevertWhen_InvalidRecentBlock() public {
        vm.mockCall(
            verifier.BEACON_ROOTS(),
            abi.encode(fixture.data.recentBlock.rootsTimestamp),
            abi.encode(hex"deadbeef")
        );

        vm.expectRevert(IBaseVerifier.InvalidBlockHeader.selector);
        verifier.processWithdrawalProof(fixture.data);
    }

    function test_processWithdrawalProof_RevertWhen_InvalidWithdrawalBlock() public {
        // Breaking something in the header so its hashTreeRoot no longer matches the entry in `block_roots`.
        fixture.data.withdrawalBlock.header.parentRoot = someBytes32();

        vm.expectRevert(SSZ.InvalidProof.selector);
        verifier.processWithdrawalProof(fixture.data);
    }

    function test_processWithdrawalProof_RevertWhen_BlockRootNotInRange_TargetNotBeforeRecent() public {
        // target == recent: the recent block's own root is not yet in its state's ring buffer.
        fixture.data.withdrawalBlock.header.slot = fixture.data.recentBlock.header.slot;
        vm.expectRevert(IBaseVerifier.BlockRootNotInRange.selector);
        verifier.processWithdrawalProof(fixture.data);

        // target > recent: target hasn't been built yet from the recent state's perspective.
        fixture.data.withdrawalBlock.header.slot = fixture.data.recentBlock.header.slot.inc();
        vm.expectRevert(IBaseVerifier.BlockRootNotInRange.selector);
        verifier.processWithdrawalProof(fixture.data);
    }

    function test_processWithdrawalProof_RevertWhen_BlockRootNotInRange_DistanceExceedsRing() public {
        // setUp pins FIRST_SUPPORTED_SLOT to `withdrawalBlock.slot - 1`, so there's no room to
        // shift the withdrawal slot more than SLOTS_PER_HISTORICAL_ROOT slots behind the recent
        // slot without also tripping the UnsupportedSlot guard. Instead, shift the recent block
        // far ahead and re-mock EIP-4788 (bumping its `slot` changes its hashTreeRoot, so the
        // anchor returned by the system contract must follow).
        BeaconBlockHeader memory recentBlock = fixture.data.recentBlock.header;
        recentBlock.slot = recentBlock.slot.add(100500);
        vm.mockCall(
            verifier.BEACON_ROOTS(),
            abi.encode(fixture.data.recentBlock.rootsTimestamp),
            abi.encode(recentBlock.hashTreeRoot())
        );
        fixture.data.recentBlock.header = recentBlock;

        // Push the withdrawal slot one slot past the ring buffer edge.
        fixture.data.withdrawalBlock.header.slot = Slot.wrap(recentBlock.slot.unwrap() - 8192 - 1);

        vm.expectRevert(IBaseVerifier.BlockRootNotInRange.selector);
        verifier.processWithdrawalProof(fixture.data);
    }

    function test_processWithdrawalProof_RevertWhen_VerifierEth1AndValidatorCompounding() public {
        address withdrawalAddress = fixture.data.withdrawal.object.withdrawalAddress;
        assertEq(verifier.WITHDRAWAL_CREDENTIALS(), toWC(withdrawalAddress, WCType.Eth1));
        fixture.data.validator.object.withdrawalCredentials = toWC(withdrawalAddress, WCType.Compounding);

        vm.expectRevert(IBaseVerifier.InvalidWithdrawalCredentials.selector);
        verifier.processWithdrawalProof(fixture.data);
    }

    function test_processWithdrawalProof_RevertWhen_InvalidWithdrawalAddress() public {
        fixture.data.withdrawal.object.withdrawalAddress = nextAddress();

        vm.expectRevert(IBaseVerifier.InvalidWithdrawalAddress.selector);
        verifier.processWithdrawalProof(fixture.data);
    }

    function test_processWithdrawalProof_RevertWhen_InvalidPublicKey() public {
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
        verifier.processWithdrawalProof(fixture.data);
    }

    function test_processWithdrawalProof_RevertWhen_ValidatorSlashed() public {
        fixture.data.validator.object.slashed = true;

        vm.expectRevert(IBaseVerifier.ValidatorIsSlashed.selector);
        verifier.processWithdrawalProof(fixture.data);
    }

    function test_processWithdrawalProof_RevertWhen_ValidatorIsNotWithdrawable() public {
        fixture.data.validator.object.withdrawableEpoch = fixture.data.withdrawalBlock.header.slot.unwrap() / 32 + 1;

        vm.expectRevert(IBaseVerifier.ValidatorIsNotWithdrawable.selector);
        verifier.processWithdrawalProof(fixture.data);
    }

    function test_processWithdrawalProof_RevertWhen_ValidatorIndexDoesNotMatch() public {
        fixture.data.withdrawal.object.validatorIndex = fixture.data.validator.index + 1;

        vm.expectRevert(IBaseVerifier.InvalidValidatorIndex.selector);
        verifier.processWithdrawalProof(fixture.data);
    }

    function test_processWithdrawalProof_RevertWhen_PartialWithdrawal() public {
        // 32 ether in gwei * 9000 / 10000 = 28_800_000_000 gwei = 28.8 ether
        fixture.data.withdrawal.object.amount = 28_800_000_000 - 1;

        vm.expectRevert(IVerifier.PartialWithdrawal.selector);
        verifier.processWithdrawalProof(fixture.data);
    }

    function test_processWithdrawalProof_RevertWhen_PartialWithdrawal_WithAddedBalance() public {
        vm.mockCall(
            address(module),
            abi.encodeWithSelector(
                ICSModule.getKeyConfirmedBalances.selector,
                fixture.data.validator.nodeOperatorId,
                fixture.data.validator.keyIndex,
                1
            ),
            abi.encode(UintArr(100 ether))
        );

        // absolute = 100 + 32 = 132 ether; 132 ether in gwei * 9000 / 10000 = 118_800_000_000 gwei = 118.8 ether
        fixture.data.withdrawal.object.amount = 118_800_000_000 - 1;

        vm.expectRevert(IVerifier.PartialWithdrawal.selector);
        verifier.processWithdrawalProof(fixture.data);
    }

    function test_processWithdrawalProof_RevertWhen_PartialWithdrawal_MaxEffectiveBalance() public {
        // Mock keyConfirmedBalance for a fully consolidated validator (2048 - 32 = 2016 ETH added).
        vm.mockCall(
            address(module),
            abi.encodeWithSelector(
                ICSModule.getKeyConfirmedBalances.selector,
                fixture.data.validator.nodeOperatorId,
                fixture.data.validator.keyIndex,
                1
            ),
            abi.encode(UintArr(2016 ether))
        );

        // threshold = 2048 * 9000 / 10000 = 1843.2 ETH = 1_843_200_000_000 gwei
        // Reverts before SSZ proof check, so modifying amount is safe.
        fixture.data.withdrawal.object.amount = 1_843_200_000_000 - 1;

        vm.expectRevert(IVerifier.PartialWithdrawal.selector);
        verifier.processWithdrawalProof(fixture.data);
    }

    function test_processWithdrawalProof_HappyPath_MaxEffectiveBalance() public {
        // threshold = 2048 * 9000 / 10000 = 1843.2 ETH = 1_843_200_000_000 gwei
        // Reload fixture with the minimal expected withdrawal amount.
        _loadFixture({ fork: "electra", offset: 11, amountGwei: 1_843_200_000_000 });
        _setMocks();

        // Mock keyConfirmedBalance for a fully consolidated validator (2048 - 32 = 2016 ETH added).
        vm.mockCall(
            address(module),
            abi.encodeWithSelector(
                ICSModule.getKeyConfirmedBalances.selector,
                fixture.data.validator.nodeOperatorId,
                fixture.data.validator.keyIndex,
                1
            ),
            abi.encode(UintArr(2016 ether))
        );

        WithdrawnValidatorInfo memory withdrawals = WithdrawnValidatorInfo({
            nodeOperatorId: 0,
            keyIndex: 0,
            exitBalance: uint256(fixture.data.withdrawal.object.amount) * 1e9
        });

        vm.expectCall(
            address(module),
            abi.encodeWithSelector(IBaseModule.reportRegularWithdrawnValidator.selector, withdrawals)
        );

        verifier.processWithdrawalProof(fixture.data);
    }

    function test_processWithdrawalProof_HappyPath_WithAddedBalance() public {
        // Use a small verified added balance so the threshold stays below the fixture's 32 ETH withdrawal.
        // absolute = 3 ether + 32 ether = 35 ether; threshold = 35 * 9000 / 10000 = 31.5 ETH < 32 ETH
        vm.mockCall(
            address(module),
            abi.encodeWithSelector(
                ICSModule.getKeyConfirmedBalances.selector,
                fixture.data.validator.nodeOperatorId,
                fixture.data.validator.keyIndex,
                1
            ),
            abi.encode(UintArr(3 ether))
        );

        WithdrawnValidatorInfo memory withdrawals = WithdrawnValidatorInfo({
            nodeOperatorId: 0,
            keyIndex: 0,
            exitBalance: uint256(fixture.data.withdrawal.object.amount) * 1e9
        });

        vm.expectCall(
            address(module),
            abi.encodeWithSelector(IBaseModule.reportRegularWithdrawnValidator.selector, withdrawals)
        );

        verifier.processWithdrawalProof(fixture.data);
    }

    function test_processWithdrawalProof_ZeroWithdrawalIndex() public {
        {
            _loadFixture({ fork: "electra", offset: 0, amountGwei: 32e9 });
            _setMocks();
        }

        _processWithdrawalProof_HappyPath();
    }

    function test_processWithdrawalProof_ForkBeforeGloas() public {
        {
            _loadFixture({ fork: "electra", offset: 11, amountGwei: 32e9 });
            _setMocks();
        }

        verifier = new Verifier({
            withdrawalCredentials: fixture.data.validator.object.withdrawalCredentials,
            module: address(module),
            slotsPerEpoch: 32,
            secondsPerSlot: 12,
            firstSupportedSlot: fixture.data.withdrawalBlock.header.slot.dec(),
            gloasSlot: fixture.data.recentBlock.header.slot.inc(),
            capellaSlot: Slot.wrap(0),
            minWithdrawalRatio: MIN_WITHDRAWAL_RATIO,
            admin: admin
        });

        _processWithdrawalProof_HappyPath();
    }

    function test_processWithdrawalProof_ForkAtGloas() public {
        {
            _loadFixture({ fork: "gloas", offset: 11, amountGwei: 32e9 });
            _setMocks();
        }

        verifier = new Verifier({
            withdrawalCredentials: fixture.data.validator.object.withdrawalCredentials,
            module: address(module),
            slotsPerEpoch: 32,
            secondsPerSlot: 12,
            firstSupportedSlot: fixture.data.withdrawalBlock.header.slot.dec(),
            gloasSlot: fixture.data.withdrawalBlock.header.slot,
            capellaSlot: Slot.wrap(0),
            minWithdrawalRatio: MIN_WITHDRAWAL_RATIO,
            admin: admin
        });

        _processWithdrawalProof_HappyPath();
    }

    function test_processWithdrawalProof_ForkAfterGloas() public {
        {
            _loadFixture({ fork: "gloas", offset: 11, amountGwei: 32e9 });
            _setMocks();
        }

        verifier = new Verifier({
            withdrawalCredentials: fixture.data.validator.object.withdrawalCredentials,
            module: address(module),
            slotsPerEpoch: 32,
            secondsPerSlot: 12,
            firstSupportedSlot: fixture.data.withdrawalBlock.header.slot.dec(),
            gloasSlot: fixture.data.withdrawalBlock.header.slot.dec(),
            capellaSlot: Slot.wrap(0),
            minWithdrawalRatio: MIN_WITHDRAWAL_RATIO,
            admin: admin
        });

        _processWithdrawalProof_HappyPath();
    }

    function _processWithdrawalProof_HappyPath() public {
        WithdrawnValidatorInfo memory withdrawals = WithdrawnValidatorInfo({
            nodeOperatorId: 0,
            keyIndex: 0,
            exitBalance: uint256(fixture.data.withdrawal.object.amount) * 1e9
        });

        vm.expectCall(
            address(module),
            abi.encodeWithSelector(IBaseModule.reportRegularWithdrawnValidator.selector, withdrawals)
        );

        verifier.processWithdrawalProof(fixture.data);
    }

    function _setMocks() internal {
        vm.mockCall(
            verifier.BEACON_ROOTS(),
            abi.encode(fixture.data.recentBlock.rootsTimestamp),
            abi.encode(fixture.blockRoot)
        );

        vm.mockCall(
            address(module),
            abi.encodeWithSelector(IBaseModule.getSigningKeys.selector, 0, 0),
            abi.encode(fixture.data.validator.object.pubkey)
        );

        vm.mockCall(
            address(module),
            abi.encodeWithSelector(
                ICSModule.getKeyConfirmedBalances.selector,
                fixture.data.validator.nodeOperatorId,
                fixture.data.validator.keyIndex,
                1
            ),
            abi.encode(UintArr(0))
        );

        vm.mockCall(address(module), abi.encodeWithSelector(IBaseModule.reportRegularWithdrawnValidator.selector), "");
    }

    function _loadFixture(string memory fork, uint8 offset, uint256 amountGwei) internal {
        string[] memory cmd = new string[](6);
        cmd[0] = "node";
        cmd[1] = "--no-warnings";
        cmd[2] = "test/fixtures/Verifier/withdrawal.mjs";
        cmd[3] = offset.toString();
        cmd[4] = Strings.toString(amountGwei);
        cmd[5] = fork;
        bytes memory res = vm.ffi(cmd);
        fixture = abi.decode(res, (Fixture));
    }

    function ffi_interface(Fixture memory) external {}
}
