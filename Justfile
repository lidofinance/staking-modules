set dotenv-load

# Restrict Foundry parallelism by default; override from the caller when needed.
export FOUNDRY_THREADS := env("FOUNDRY_THREADS", "4")
export FOUNDRY_COMPUTE_UNITS_PER_SECOND := env("FOUNDRY_COMPUTE_UNITS_PER_SECOND", "200")

# Make forked Anvil more tolerant to transient upstream RPC failures.
export ANVIL_FORK_RETRIES := env("ANVIL_FORK_RETRIES", "15")
export ANVIL_FORK_RETRY_BACKOFF := env("ANVIL_FORK_RETRY_BACKOFF", "1000")
export ANVIL_FORK_TIMEOUT := env("ANVIL_FORK_TIMEOUT", "90000")

# Make forked Forge tests more tolerant to transient upstream RPC failures.
export FOUNDRY_FORK_RETRIES := env("FOUNDRY_FORK_RETRIES", "15")
export FOUNDRY_FORK_RETRY_BACKOFF := env("FOUNDRY_FORK_RETRY_BACKOFF", "1000")

chain := env_var_or_default("CHAIN", "mainnet")
chain_script_suffix := if chain == "mainnet" {
    "Mainnet"
} else if chain == "hoodi" {
    "Hoodi"
} else if chain == "local-devnet" {
    "LocalDevNet"
} else {
    error("Unsupported chain " + chain + ". Supported: mainnet, hoodi, local-devnet")
}
anvil_host := env_var_or_default("ANVIL_IP_ADDR", "127.0.0.1")
anvil_port := env_var_or_default("ANVIL_PORT", "8545")
anvil_rpc_url := "http://" + anvil_host + ":" + anvil_port
disable_code_size_limit := if env("DISABLE_CODE_SIZE_LIMIT", "") != "" { "--disable-code-size-limit" } else { "" }
# Same EVM rules as `evm_version` in foundry.toml.
anvil_hardfork := "--hardfork amsterdam"
local_artifacts_dir := "./artifacts/local" / chain
votes_dir := env("VOTES_DIR", "./artifacts" / chain / "votes")
# Gas limit of the Dual Governance execute transaction; set so cast skips estimating it.
dg_execute_gas_limit := env("DG_EXECUTE_GAS_LIMIT", "100000000")

# Shared deployment helpers
_assert-clean-workspace:
    #!/usr/bin/env bash
    set -euo pipefail

    if [ "${ALLOW_DIRTY_LIVE_DEPLOY:-}" = "1" ]; then
        echo "Skipping clean workspace check because ALLOW_DIRTY_LIVE_DEPLOY=1." >&2
        exit 0
    fi

    if [ -n "$(git status --porcelain=v1 --untracked-files=all)" ]; then
        echo "Live deployment requires a clean git workspace." >&2
        git status --short >&2
        exit 1
    fi

_deploy-generic deploy_script_path rpc_url *args:
    forge script {{deploy_script_path}} --sig="run(string)" --rpc-url {{rpc_url}} --broadcast --slow {{args}} -- `git rev-parse HEAD`

[confirm("You are about to broadcast deployment transactions to the network. Are you sure?")]
_deploy-live-generic deploy_script_path *args:
    just _assert-clean-workspace
    just _deploy-live-generic-no-confirm {{deploy_script_path}} --broadcast --verify {{args}}

_deploy-live-generic-no-confirm deploy_script_path *args:
    forge script {{deploy_script_path}} --sig="run(string)" --force --rpc-url ${RPC_URL} {{args}} -- `git rev-parse HEAD`

_deploy-live-generic-dry deploy_script_path *args:
    just _deploy-live-generic-no-confirm {{deploy_script_path}} {{args}}

_verify-live-generic deploy_script_path *args:
    forge script {{deploy_script_path}} --sig="run(string)" --rpc-url ${RPC_URL} --verify {{args}} --unlocked -- `git rev-parse HEAD`

# Shared artifact helpers
_finalize-broadcast-artifacts script_name rpc_url dry_prefix json_name deploy_config_path:
    just _merge-external-libraries "{{deploy_config_path}}" \
        ./broadcast/{{script_name}}.s.sol/$(cast chain-id --rpc-url "{{rpc_url}}"){{dry_prefix}}/{{json_name}}

_copy-file src_path dest_path:
    mkdir -p "$(dirname "{{dest_path}}")"
    cp "{{src_path}}" "{{dest_path}}"

# Non-live runs write to a fresh copy of the artifacts of the chain instead of the tracked ones
_local-artifacts:
    rm -rf {{local_artifacts_dir}}
    cp -r ./artifacts/{{chain}} {{local_artifacts_dir}}

_merge-external-libraries deploy_config_path broadcast_path:
    #!/usr/bin/env bash
    set -euo pipefail
    # Requires jq of a version that keeps the uint256 literals intact, @see `just check-tools`.
    merged=$(mktemp)
    trap 'rm -f "$merged"' EXIT
    jq --slurpfile tx "{{broadcast_path}}" -f script/mergeExternalLibraries.jq "{{deploy_config_path}}" > "$merged"
    mv "$merged" "{{deploy_config_path}}"

# Shared local fork helpers
_local-private-key:
    @jq -re '.private_keys[0]' localhost.json

# Start local anvil fork when needed.
# Prints owned PID; prints nothing when reusing an already running fork.
_fork-up:
    #!/usr/bin/env bash
    set -euo pipefail

    if nc -z -w 1 {{anvil_host}} {{anvil_port}} > /dev/null 2>&1; then
        just _warn "anvil process is already running at {{anvil_rpc_url}}; reusing existing process." >&2
        exit 0
    fi

    rpc_url="${RPC_URL:-}"
    if [ -z "${rpc_url}" ]; then
        just _warn "RPC_URL is required to start anvil fork." >&2
        exit 1
    fi

    anvil -f "${rpc_url}" --host {{anvil_host}} --port {{anvil_port}} \
        --config-out localhost.json {{anvil_hardfork}} {{disable_code_size_limit}} \
        --compute-units-per-second "${FOUNDRY_COMPUTE_UNITS_PER_SECOND}" \
        --retries "${ANVIL_FORK_RETRIES}" \
        --fork-retry-backoff "${ANVIL_FORK_RETRY_BACKOFF}" \
        --timeout "${ANVIL_FORK_TIMEOUT}" \
        > /dev/null 2>&1 < /dev/null &
    anvil_pid=$!
    # Guard against hanging forever when anvil fails to accept connections.
    start_deadline_epoch=$(( $(date +%s) + 60 ))

    while ! nc -z -w 1 {{anvil_host}} {{anvil_port}} > /dev/null 2>&1; do
        if ! kill -0 "${anvil_pid}" 2>/dev/null; then
            wait "${anvil_pid}" || true
            just _warn "failed to start anvil at {{anvil_rpc_url}}." >&2
            exit 1
        fi

        if [ "$(date +%s)" -ge "${start_deadline_epoch}" ]; then
            kill "${anvil_pid}" 2>/dev/null || true
            wait "${anvil_pid}" || true
            just _warn "timed out waiting for anvil at {{anvil_rpc_url}}." >&2
            exit 1
        fi

        sleep 1
    done

    printf "%s\n" "${anvil_pid}"

_fork-up-and-down:
    #!/usr/bin/env bash
    set -euo pipefail

    # Emit snippet for `eval`: bind pid and install cleanup trap in the caller shell.
    # If fork is reused (already running), owned_anvil_pid is empty and cleanup is a no-op.
    owned_anvil_pid="$(just _fork-up)"
    cat <<EOF
    owned_anvil_pid="${owned_anvil_pid}"
    if [ -n "\${owned_anvil_pid}" ]; then
        just _info "local anvil fork started at {{anvil_rpc_url}} (pid: \${owned_anvil_pid}); it will be stopped on recipe exit."
    fi

    __fork_cleanup() {
        if [ -z "\${owned_anvil_pid}" ]; then
            return 0
        fi

        if ! kill -0 "\${owned_anvil_pid}" 2>/dev/null; then
            return 0
        fi

        if ! ps -p "\${owned_anvil_pid}" -o comm= 2>/dev/null | grep -qx "anvil"; then
            return 0
        fi

        if kill "\${owned_anvil_pid}" 2>/dev/null; then
            just _info "local anvil fork stopped (pid: \${owned_anvil_pid})."
        fi
    }
    trap __fork_cleanup EXIT
    EOF

# Recipe modules
import? ".local.just"
import "fork.just"
import "csm.just"
import "csm0x02.just"
import "curated.just"
import "tools.just"

# Default and top-level workflows
default: clean deps build test-all

build *args:
    forge build src {{args}}

clean:
    forge clean
    rm -rf cache broadcast out node_modules

deps:
    yarn workspaces focus --all --production

deps-dev:
    yarn workspaces focus --all && npx husky install

lint-solhint:
    yarn lint:solhint

lint-foundry *args:
    forge lint {{args}}

lint-fix:
    yarn lint:fix

lint:
    just lint-foundry
    yarn lint:check
    just bind-json-check

# Generate the JSON (de)serialization bindings for the deployment params structs
bind-json out=`forge config --json | jq -r .bind_json.out`:
    #!/usr/bin/env bash
    set -euo pipefail
    forge bind-json "{{out}}" >/dev/null
    sed -i.bak 's/) public pure returns (/) internal pure returns (/' "{{out}}"
    rm -f "{{out}}.bak"

# Check that the generated bindings are in sync with the structs
bind-json-check:
    #!/usr/bin/env bash
    set -euo pipefail
    bindings=$(forge config --json | jq -r .bind_json.out)
    expected=$(mktemp)
    trap 'rm -f "$expected"' EXIT
    just bind-json "$expected"
    if ! diff -u "$bindings" "$expected"; then
        echo "$bindings is out of date, run \`just bind-json\`" >&2
        exit 1
    fi

test-all:
    #!/usr/bin/env bash
    set -euo pipefail

    # Run unit tests in parallel with local fork flows, but always wait to preserve failures.
    just test-unit &
    unit_pid=$!

    if ! just test-local; then
        wait "${unit_pid}" || true
        exit 1
    fi

    wait "${unit_pid}"

# Run all local fork deployment/integration flows across modules.
# Must be sequential because local flows share one anvil endpoint.
test-local *args:
    just test-csm-local {{args}}
    just test-curated-local {{args}}
    just test-csm0x02-local {{args}}

# Run all unit tests
test-unit *args:
    env -u FOUNDRY_THREADS forge test --skip script --no-match-path 'test/fork/**' -vvv {{args}}

# Run all deployment tests that should be executed against full scratch deployment before the module activation vote
test-deployment-full-scratch *args:
    forge test --match-path 'test/fork/deployment/*' --no-match-test '.*_afterVote.*' \
        -vvv --show-progress --summary --detailed {{args}}

# Run all deployment tests that should be executed against full scratch deployment after the module activation vote
test-deployment-full-afterVote *args:
    forge test --match-path 'test/fork/deployment/*' --no-match-test '.*_scratch.*' \
        -vvv --show-progress --summary --detailed {{args}}

# Run all integration tests
test-integration *args:
    forge test --match-path 'test/fork/integration/**' \
        -vvv --show-progress --summary --detailed {{args}}

# Run all integration tests on a local fork with the pending votes of the chain simulated
test-integration-fork *args:
    #!/usr/bin/env bash
    set -euo pipefail

    eval "$(just _fork-up-and-down)"
    export RPC_URL={{anvil_rpc_url}}
    export VOTE_PREV_BLOCK="$(cast block-number --rpc-url "$RPC_URL")"
    just vote-pending
    just test-votes {{args}}
    just test-integration {{args}}

# Run the tests of the pending votes simulated right after VOTE_PREV_BLOCK.
# One thread, as concurrent reads of past blocks through anvil are flaky.
test-votes *args:
    VOTES_DIR={{votes_dir}} forge test --match-path 'test/fork/votes/**' --threads 1 -vvv {{args}}

# Deploy the Phase-2 upgrade of every module into a fresh copy of the chain artifacts on the local fork
deploy-phase2-upgrade *args: _local-artifacts
    #!/usr/bin/env bash
    set -euo pipefail

    for module in csm csm0x02 curated; do
        just _deploy-phase2-upgrade "${module}" {{anvil_rpc_url}} {{local_artifacts_dir}} --broadcast {{args}}
    done

# Deploy the Phase-2 upgrade on a local fork, simulate the pending votes and run their tests for every module
test-phase2-upgrade-local *args:
    #!/usr/bin/env bash
    set -euo pipefail

    eval "$(just _fork-up-and-down)"

    just deploy-phase2-upgrade --silent --private-key="$(just _local-private-key)" {{disable_code_size_limit}}
    export VOTES_DIR={{local_artifacts_dir}}/votes
    export RPC_URL={{anvil_rpc_url}}
    export VOTE_PREV_BLOCK="$(cast block-number --rpc-url "$RPC_URL")"
    just vote-pending
    for module in csm csm0x02 curated; do
        DEPLOY_CONFIG={{local_artifacts_dir}}/"${module}"/$(just _phase2-upgrade-config-name "${module}") \
            just test-votes {{args}}
    done

# Execute the pending votes as one Dual Governance proposal on the local fork and print the gas of its execution
vote-pending-dg:
    #!/usr/bin/env bash
    set -euo pipefail

    rpc={{anvil_rpc_url}}
    proposal={{local_artifacts_dir}}/dg-proposal.json
    VOTES_DIR={{votes_dir}} PROPOSAL_FILE="${proposal}" \
        forge script SimulateVote --sig="writeDualGovernanceProposal()" --rpc-url "${rpc}" --silent
    timelock=$(jq -r .timelock "${proposal}")
    governance=$(jq -r .governance "${proposal}")

    cast rpc --rpc-url "${rpc}" anvil_impersonateAccount "${governance}" > /dev/null
    cast rpc --rpc-url "${rpc}" anvil_setBalance "${governance}" 0xDE0B6B3A7640000 > /dev/null
    cast send --rpc-url "${rpc}" --unlocked --from "${governance}" "${timelock}" "$(jq -r .submitCalldata "${proposal}")" > /dev/null
    id=$(cast call --rpc-url "${rpc}" "${timelock}" "getProposalsCount()(uint256)")
    cast rpc --rpc-url "${rpc}" evm_increaseTime "$(jq -r .afterSubmitDelay "${proposal}")" > /dev/null
    cast rpc --rpc-url "${rpc}" evm_mine > /dev/null
    cast send --rpc-url "${rpc}" --unlocked --from "${governance}" "${timelock}" "schedule(uint256)" "${id}" > /dev/null
    cast rpc --rpc-url "${rpc}" anvil_stopImpersonatingAccount "${governance}" > /dev/null
    cast rpc --rpc-url "${rpc}" evm_increaseTime "$(jq -r .afterScheduleDelay "${proposal}")" > /dev/null
    cast rpc --rpc-url "${rpc}" evm_mine > /dev/null

    receipt=$(cast send --rpc-url "${rpc}" --private-key "$(just _local-private-key)" --json \
        --gas-limit {{dg_execute_gas_limit}} --timeout 900 "${timelock}" "execute(uint256)" "${id}")
    receipt=$(jq '.data // .' <<< "${receipt}")
    echo "Proposal ${id}: $(jq -r .stepsCount "${proposal}") steps, status $(jq -r .status <<< "${receipt}"), gas used $(cast to-dec "$(jq -r .gasUsed <<< "${receipt}")")"

# Deploy the Phase-2 upgrade on a local fork and execute it as one Dual Governance proposal, printing its gas
gas-phase2-upgrade-local *args:
    #!/usr/bin/env bash
    set -euo pipefail

    eval "$(just _fork-up-and-down)"

    just deploy-phase2-upgrade --silent --private-key="$(just _local-private-key)" {{disable_code_size_limit}} {{args}}
    VOTES_DIR={{local_artifacts_dir}}/votes just vote-pending-dg

_phase2-upgrade-config-name module:
    @echo {{ if module == "csm" { "upgrade-v3-" + chain + ".json" } else { "deploy-" + chain + ".json" } }}

_phase2-upgrade-script module:
    @echo {{ if module == "csm" { "script/csm/DeployPhase2Upgrade" + chain_script_suffix + ".s.sol:DeployPhase2Upgrade" + chain_script_suffix } else if module == "csm0x02" { "script/csm0x02/DeployCSM0x02Phase2Upgrade" + chain_script_suffix + ".s.sol:DeployCSM0x02Phase2Upgrade" + chain_script_suffix } else { "script/curated/DeployPhase2Upgrade" + chain_script_suffix + ".s.sol:DeployPhase2Upgrade" + chain_script_suffix } }}

_deploy-phase2-upgrade module rpc_url artifacts_dir *args:
    DEPLOY_CONFIG={{artifacts_dir}}/{{module}}/$(just _phase2-upgrade-config-name {{module}}) \
    VOTES_DIR={{artifacts_dir}}/votes \
    forge script $(just _phase2-upgrade-script {{module}}) --sig="deployUpgrade(string)" \
        --rpc-url {{rpc_url}} --slow {{args}} -- `git rev-parse HEAD`

# Run tests for utility contracts
test-utils *args:
    forge test --match-path 'test/fork/utils/*' \
        -vvv --show-progress --summary --detailed {{args}}

gas-report:
    #!/usr/bin/env python

    import subprocess
    import re

    command = "just test-unit --nmt 'testFuzz.+' --gas-report"

    try:
        output = subprocess.check_output(command, shell=True, text=True)
    except subprocess.CalledProcessError as e:
        print(e.output)
        raise

    lines = output.split('\n')

    filename = 'GAS.md'
    to_print = False
    skip_next = False

    with open(filename, 'w') as fh:
        for line in lines:
            if skip_next:
                skip_next = False
                continue

            if line.startswith('|'):
                to_print = True

            if line.startswith('| Deployment Cost'):
                to_print = False
                skip_next = True

            if re.match(r"Ran \d+ test suites", line):
                break

            if to_print:
                fh.write(line + '\n')

    print(f"Done. Gas report saved to {filename}")

coverage *args:
    forge coverage --no-match-coverage '(test|script)' --no-match-path 'test/fork/*' {{args}}

# Run coverage and save the report in LCOV file.
coverage-lcov *args:
    forge coverage --no-match-coverage '(test|script)' --no-match-path 'test/fork/*' --report lcov {{args}}

# Prints the address-to-contract map for diffyscan, e.g. `just diffyscan-contracts broadcast/DeployMainnet.s.sol/1`
diffyscan-contracts *args:
    yarn generate:diffyscan {{args}}

oz-upgrades:
    #!/usr/bin/env bash
    set -euo pipefail

    CURR_DIR=$(pwd)
    REFERENCE_REF="${OZ_UPGRADES_REFERENCE_REF:-v2.0}"
    REFERENCE_REPO="${OZ_UPGRADES_REFERENCE_REPO:-$CURR_DIR}"
    TMP_DIR=$(mktemp -d)
    trap 'rm -rf "$TMP_DIR"' EXIT

    # OpenZeppelin validates only full build-info. Do not use `just build --skip=...` here.
    FOUNDRY_PROFILE=upgrades forge clean
    FOUNDRY_PROFILE=upgrades forge build

    git clone --branch "$REFERENCE_REF" "$REFERENCE_REPO" "$TMP_DIR"

    cd "$TMP_DIR"
    just deps
    FOUNDRY_PROFILE=upgrades forge clean
    FOUNDRY_PROFILE=upgrades forge build
    cd "$CURR_DIR"

    rm -rf out/v2
    cp -r "$TMP_DIR/out/build-info" out/v2

    # Muted some errors globally
    #   --unsafeAllowLinkedLibraries due to no support for linked libraries in upgrades-core
    #   --unsafeAllow=constructor,state-variable-immutable - all the contracts have immutables with safe usage
    #
    # Expected CSM v2 -> v3 findings:
    # - CSModule: the old linear variables were moved to ModuleLinearStorage.BaseModuleStorage accessed at slot 0.
    #   OZ does not match top-level variables with struct fields accessed through assembly and reports them as deleted.
    #   Slots 0, 5, 6, 7, 8, and 9 preserve their meanings. Slots 1-2 replace the legacy queue with
    #   `totalWithdrawnValidators` and `upToDateOperatorDepositInfoCount` in `finalizeUpgradeV3`. Slots 3-4 reuse
    #   fields nullified in `finalizeUpgradeV2` for key balance mappings.
    # - Accounting: slot 0 replaces `_feeDistributorOld`, nullified in `finalizeUpgradeV2`, with `_rewardsClaimers`.
    # - FeeOracle: slots 0-1 replace deprecated values, nullified in `finalizeUpgradeV2`, with `__freeSlot1/2`.
    # - ParametersRegistry: only names changed for existing penalty/fee fields; slots and types are preserved.
    # - VettedGate: referral program storage was removed and is no longer used after the v3 vote migration.
    # - ExitPenalties: only struct member names changed for existing penalty/fee fields; slots and types are preserved.
    # - FeeDistributor and ValidatorStrikes: no storage layout changes are expected.

    npx --yes @openzeppelin/upgrades-core validate --contract=CSModule --reference=v2:CSModule --referenceBuildInfoDirs=out/v2 \
        --unsafeAllowLinkedLibraries --unsafeAllow=constructor,state-variable-immutable || true
    npx --yes @openzeppelin/upgrades-core validate --contract=ParametersRegistry --reference=v2:CSParametersRegistry --referenceBuildInfoDirs=out/v2 \
        --unsafeAllowLinkedLibraries --unsafeAllow=constructor,state-variable-immutable --unsafeAllowRenames || true
    npx --yes @openzeppelin/upgrades-core validate --contract=FeeOracle --reference=v2:CSFeeOracle --referenceBuildInfoDirs=out/v2 \
        --unsafeAllowLinkedLibraries --unsafeAllow=constructor,state-variable-immutable || true
    npx --yes @openzeppelin/upgrades-core validate --contract=VettedGate --reference=v2:VettedGate --referenceBuildInfoDirs=out/v2 \
        --unsafeAllowLinkedLibraries --unsafeAllow=constructor,state-variable-immutable || true
    npx --yes @openzeppelin/upgrades-core validate --contract=Accounting --reference=v2:CSAccounting --referenceBuildInfoDirs=out/v2 \
        --unsafeAllowLinkedLibraries --unsafeAllow=constructor,state-variable-immutable || true
    npx --yes @openzeppelin/upgrades-core validate --contract=FeeDistributor --reference=v2:CSFeeDistributor --referenceBuildInfoDirs=out/v2 \
        --unsafeAllowLinkedLibraries --unsafeAllow=constructor,state-variable-immutable || true
    npx --yes @openzeppelin/upgrades-core validate --contract=ExitPenalties --reference=v2:CSExitPenalties --referenceBuildInfoDirs=out/v2 \
        --unsafeAllowLinkedLibraries --unsafeAllow=constructor,state-variable-immutable --unsafeAllowRenames || true
    npx --yes @openzeppelin/upgrades-core validate --contract=ValidatorStrikes --reference=v2:CSStrikes --referenceBuildInfoDirs=out/v2 \
        --unsafeAllowLinkedLibraries --unsafeAllow=constructor,state-variable-immutable || true

make-fork *args:
    @if nc -z -w 1 {{anvil_host}} {{anvil_port}} > /dev/null 2>&1; \
        then just _warn "anvil process is already running at {{anvil_rpc_url}}. Make sure it's connected to the right network and in the right state."; \
        else exec anvil -f ${RPC_URL} --host {{anvil_host}} --port {{anvil_port}} --config-out localhost.json {{anvil_hardfork}} {{disable_code_size_limit}} --timeout 90000 {{args}}; \
    fi

kill-fork:
    @-pkill anvil && just _warn "anvil process is killed"

_warn message:
    @tput setaf 3 && printf "[WARNING]" && tput sgr0 && echo " {{message}}"

_info message:
    @tput setaf 6 && printf "[INFO]" && tput sgr0 && echo " {{message}}"
