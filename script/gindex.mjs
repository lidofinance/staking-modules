// The script can be used to find the gindicies required for Verifier deployment.

import { ssz } from "@lodestar/types";

const FIELDS = [
  ["gIWithdrawals", ["payloadExpectedWithdrawals"]],
  ["gIValidators", ["validators"]],
  ["gIBalances", ["balances"]],
  ["gIBlockRoots", ["blockRoots"]],
  ["gIHistoricalSummaries", ["historicalSummaries"]],
];

for (const [name, path] of FIELDS) {
  const gI = ssz.gloas.BeaconState.getPathInfo(path).gindex;
  console.log(`gloas::${name}:`, `0x${gI.toString(16)}`);
}
