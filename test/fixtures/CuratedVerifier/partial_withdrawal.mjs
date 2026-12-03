// Usage: node partial_withdrawal.mjs <recent|historical> <fork> <recent_fork> [balance_gwei=100e9] [withdrawal_offset=11]
//   [withdrawal_validator_index=<validator index>]
//
// Builds a withdrawal in the state of the block that contained it, of the `fork`, and a validator with its balance in
// the state of the recent block, of the `recent_fork`, and provides a `ProcessPartialWithdrawalInput` fixture for them.
// The withdrawal block is proven against the recent state: through `block_roots` for `recent` and through
// `historical_summaries` for `historical`.

"use strict";

import assert from "node:assert";
import { createHash } from "crypto";

import { ssz } from "@lodestar/types";
import { createProof, ProofType, concatGindices } from "@chainsafe/persistent-merkle-tree";
import { encodeParameters } from "web3-eth-abi";

import CuratedVerifierPartialWithdrawalBase from "../../../out/CuratedVerifier.t.sol/CuratedVerifierPartialWithdrawalBase.json" with { type: "json" };

const SLOTS_PER_EPOCH = 32;
const SLOTS_PER_HISTORICAL_ROOT = 8192;

const MAX_VALIDATORS = 1_000;
const MAX_WITHDRAWALS = 16;

/**
 * @param {Object} opts
 * @param {"recent"|"historical"} opts.variant - How the withdrawal block is proven against the recent state.
 * @param {string} opts.fork - Fork of the withdrawal block's state, from the `ssz` library.
 * @param {string} opts.recentFork - Fork of the recent block's state, from the `ssz` library.
 * @param {number} opts.validatorIndex - Index of a validator in the `validators` list.
 * @param {number} opts.withdrawalValidatorIndex - Validator index written into the withdrawal.
 * @param {number} opts.nodeOperatorId
 * @param {number} opts.keyIndex
 * @param {string} opts.address - Ethereum address for the withdrawal credentials.
 * @param {number} opts.credentialsPrefix - Withdrawal credentials type.
 * @param {number} opts.amount - Amount in gwei for the withdrawal.
 * @param {number} opts.balanceGwei - The validator's balance in the recent state in gwei.
 * @param {number} opts.stateEpoch - Epoch of the withdrawal block's state.
 * @param {number} opts.withdrawalOffset - Offset of the withdrawal in the withdrawals list.
 * @param {number} opts.capellaSlot - Slot of Capella fork.
 */
function main(opts) {
  assert(opts);
  assert(["recent", "historical"].includes(opts.variant));
  assert(["electra", "gloas"].includes(opts.fork));
  assert(["electra", "gloas"].includes(opts.recentFork));
  assert(opts.validatorIndex < MAX_VALIDATORS);
  assert(opts.withdrawalOffset < MAX_WITHDRAWALS);
  assert(opts.capellaSlot % SLOTS_PER_HISTORICAL_ROOT === 0);

  const faker = new Faker("seed sEed seEd");
  const Fork = ssz[opts.fork];
  const RecentFork = ssz[opts.recentFork];

  /** @type {import('@chainsafe/ssz').ContainerType} */
  const Validator = RecentFork.BeaconState.getPathInfo(["validators", 0]).type;

  /** @type {import('@lodestar/types/lib/phase0').Validator} */
  const validator = Validator.defaultView();

  validator.slashed = false;
  validator.pubkey = new Uint8Array(48).fill(18);
  validator.effectiveBalance = 32e9;
  validator.activationEligibilityEpoch = 1;
  validator.activationEpoch = 2;
  validator.exitEpoch = Number.MAX_SAFE_INTEGER;
  validator.withdrawableEpoch = Number.MAX_SAFE_INTEGER;
  validator.withdrawalCredentials = new Uint8Array([
    ...new Uint8Array([opts.credentialsPrefix]),
    ...new Uint8Array(11), // gap
    ...hexStrToBytesArr(opts.address),
  ]);

  const withdrawalState = Fork.BeaconState.defaultView();
  // The last slot of the epoch, so that the recent block of the `recent` variant is in the next epoch.
  withdrawalState.slot = (opts.stateEpoch + 1) * SLOTS_PER_EPOCH - 1;

  const withdrawalBlock = Fork.BeaconBlock.defaultView();

  /** @type {import('@chainsafe/ssz').ContainerType} */
  const Withdrawal = Fork.Withdrawals.elementType;

  const withdrawal = Withdrawal.defaultValue();

  withdrawal.index = 42;
  withdrawal.validatorIndex = opts.withdrawalValidatorIndex;
  withdrawal.address = hexStrToBytesArr(opts.address);
  withdrawal.amount = BigInt(opts.amount);

  const withdrawalValues = Array.from({ length: MAX_WITHDRAWALS }, () => Withdrawal.defaultValue());
  withdrawalValues[opts.withdrawalOffset] = withdrawal;
  const withdrawals = Fork.Withdrawals.toView(withdrawalValues);

  let pathFromStateToWithdrawals;
  if (opts.fork === "gloas") {
    withdrawalState.payloadExpectedWithdrawals = withdrawals;
    pathFromStateToWithdrawals = withdrawalState.type.getPathInfo(["payloadExpectedWithdrawals"]);
  } else {
    withdrawalBlock.body.executionPayload.withdrawals = withdrawals;
    withdrawalState.latestExecutionPayloadHeader.withdrawalsRoot = withdrawals.hashTreeRoot();
    pathFromStateToWithdrawals = withdrawalState.type.getPathInfo([
      "latestExecutionPayloadHeader",
      "withdrawalsRoot",
    ]);
    withdrawalState.tree.setNode(pathFromStateToWithdrawals.gindex, withdrawals.node);
  }

  const withdrawalProof = createProof(withdrawalState.node, {
    type: ProofType.single,
    gindex: concatGindices([
      pathFromStateToWithdrawals.gindex,
      withdrawals.type.getPropertyGindex(opts.withdrawalOffset),
    ]),
  });

  withdrawalBlock.slot = withdrawalState.slot;
  withdrawalBlock.parentRoot = faker.someBytes32();
  withdrawalBlock.stateRoot = withdrawalState.hashTreeRoot();

  // The recent state carries the validator, its balance and the withdrawal block root, in block_roots or historical_summaries.

  const summaryIndex = Math.floor(withdrawalBlock.slot / SLOTS_PER_HISTORICAL_ROOT);
  const rootIndex = withdrawalBlock.slot % SLOTS_PER_HISTORICAL_ROOT;

  const recentState = RecentFork.BeaconState.defaultView();

  recentState.validators = recentState.validators.type.toView(
    Array.from({ length: MAX_VALIDATORS }, () => Validator.defaultValue()),
  );
  recentState.validators.set(opts.validatorIndex, validator);

  recentState.balances = recentState.balances.type.toView(new Array(MAX_VALIDATORS).fill(0));
  recentState.balances.set(opts.validatorIndex, Number(opts.balanceGwei));

  let withdrawalBlockProof;

  if (opts.variant === "recent") {
    recentState.slot = withdrawalBlock.slot + 1;
    recentState.blockRoots.set(rootIndex, withdrawalBlock.hashTreeRoot());

    withdrawalBlockProof = createProof(recentState.node, {
      type: ProofType.single,
      gindex: recentState.type.getPathInfo(["blockRoots", rootIndex]).gindex,
    });
  } else {
    recentState.slot = withdrawalBlock.slot + 0x421337;

    recentState.historicalSummaries.push(recentState.historicalSummaries.type.defaultView());

    for (let s = opts.capellaSlot; s < recentState.slot; s += SLOTS_PER_HISTORICAL_ROOT) {
      const summary = RecentFork.HistoricalSummary.defaultView();
      summary.blockSummaryRoot = faker.someBytes32();
      summary.stateSummaryRoot = faker.someBytes32();

      // This branch significantly improves performance.
      if (recentState.historicalSummaries.length == summaryIndex) {
        const BlockRoots = recentState.blockRoots.type;
        const blockRoots = BlockRoots.fromJson(
          new Array(SLOTS_PER_HISTORICAL_ROOT).fill(faker.someBytes32().toString("hex")),
        );

        blockRoots[rootIndex] = withdrawalBlock.hashTreeRoot();

        const nav = recentState.type.getPathInfo([
          "historicalSummaries",
          recentState.historicalSummaries.length,
          "blockSummaryRoot",
        ]);
        summary.blockSummaryRoot = recentState.blockRoots.type.hashTreeRoot(blockRoots);
        summary.stateSummaryRoot = faker.someBytes32();
        recentState.historicalSummaries.push(summary);
        recentState.tree.setNode(nav.gindex, BlockRoots.toView(blockRoots).node);
      } else {
        recentState.historicalSummaries.push(summary);
      }
    }

    withdrawalBlockProof = createProof(recentState.node, {
      type: ProofType.single,
      gindex: concatGindices([
        recentState.type.getPathInfo(["historicalSummaries", summaryIndex, "blockSummaryRoot"])
          .gindex,
        recentState.blockRoots.type.getPropertyGindex(rootIndex),
      ]),
    });
  }

  const validatorProof = createProof(recentState.node, {
    type: ProofType.single,
    gindex: recentState.type.getPathInfo(["validators", opts.validatorIndex]).gindex,
  });

  const balanceProof = createProof(recentState.node, {
    type: ProofType.single,
    gindex: recentState.type.getPathInfo(["balances", opts.validatorIndex]).gindex,
  });

  const recentBlock = RecentFork.BeaconBlock.defaultView();
  recentBlock.slot = recentState.slot;
  recentBlock.parentRoot = faker.someBytes32();
  recentBlock.stateRoot = recentState.hashTreeRoot();

  const fixture = {
    blockRoot: recentBlock.hashTreeRoot(),
    data: {
      withdrawal: {
        offset: opts.withdrawalOffset,
        object: {
          index: withdrawal.index,
          validatorIndex: opts.withdrawalValidatorIndex,
          withdrawalAddress: opts.address,
          amount: opts.amount,
        },
        proof: withdrawalProof.witnesses,
      },
      validator: {
        index: opts.validatorIndex,
        nodeOperatorId: opts.nodeOperatorId,
        keyIndex: opts.keyIndex,
        object: {
          pubkey: validator.pubkey,
          withdrawalCredentials: validator.withdrawalCredentials,
          effectiveBalance: validator.effectiveBalance,
          slashed: validator.slashed,
          activationEligibilityEpoch: validator.activationEligibilityEpoch,
          activationEpoch: validator.activationEpoch,
          exitEpoch: validator.exitEpoch,
          withdrawableEpoch: validator.withdrawableEpoch,
        },
        proof: validatorProof.witnesses,
      },
      balance: {
        node: balanceProof.leaf,
        proof: balanceProof.witnesses,
      },
      recentBlock: {
        header: {
          slot: recentBlock.slot,
          proposerIndex: recentBlock.proposerIndex,
          parentRoot: recentBlock.parentRoot,
          stateRoot: recentBlock.stateRoot,
          bodyRoot: recentBlock.body.hashTreeRoot(),
        },
        rootsTimestamp: 42,
      },
      withdrawalBlock: {
        header: {
          slot: withdrawalBlock.slot,
          proposerIndex: withdrawalBlock.proposerIndex,
          parentRoot: withdrawalBlock.parentRoot,
          stateRoot: withdrawalBlock.stateRoot,
          bodyRoot: withdrawalBlock.body.hashTreeRoot(),
        },
        proof: withdrawalBlockProof.witnesses,
      },
    },
  };

  const ffi_interface = CuratedVerifierPartialWithdrawalBase.abi.find(
    (e) => e.name == "ffi_interface",
  );
  assert(ffi_interface);

  const calldata = encodeParameters(ffi_interface.inputs, [fixture]);
  console.log(calldata);
}

/**
 * @param {string} s
 * @returns {Uint8Array}
 */
function hexStrToBytesArr(s) {
  return Uint8Array.from(s.match(/.{1,2}/g).map((byte) => parseInt(byte, 16)));
}

class Faker {
  /**
   * @param {string|Buffer|Uint8Array} seed
   */
  constructor(seed) {
    this.seed = Buffer.from(seed);
  }

  /**
   * @returns {Buffer}
   */
  someBytes32() {
    const hash = createHash("sha256").update(this.seed).digest();
    this.seed = hash;
    return hash;
  }
}

const validatorIndex = 17;

main({
  variant: process.argv[2],
  fork: process.argv[3],
  recentFork: process.argv[4],
  validatorIndex,
  withdrawalValidatorIndex: Number(process.argv[7] || validatorIndex),
  nodeOperatorId: 1,
  keyIndex: 3,
  address: "b3e29c46ee1745724417c0c51eb2351a1c01cf36",
  credentialsPrefix: 0x02,
  amount: 1e9,
  balanceGwei: Number(process.argv[5] || "100e9"),
  stateEpoch: 100_500,
  withdrawalOffset: Number(process.argv[6] || "11"),
  capellaSlot: 0,
});
