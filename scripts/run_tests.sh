#!/usr/bin/env bash
# AI Generated
#
# Test-suite runner for the Fortran Neural Network library, invoked by the
# Makefile `test` target as the console front-end of the suite.
#
# Why this exists: several tests verify the library's fail-fast error paths
# by re-invoking themselves as a child process that must `error stop 1`.
# Under fpm's default test harness the child's EXPECTED error text and
# gfortran backtrace leak to the console, so a fully green run looks like a
# wall of errors. This runner captures the complete stdout/stderr of every
# test, prints exactly one PASS/FAIL line per test plus a final summary, and
# replays a test's captured output only when the test genuinely failed
# (including its exit status). An expected child abort therefore stays
# silent; a real failure keeps its full diagnostics.
#
# Behaviour contract (features/20261207_02_test-runner.md):
#   * Discovery and building stay fpm-driven (`fpm test --list` for names,
#     `fpm test --runner true` for linking), so adding a new
#     test/test<Name>.f90 needs no edits here. Compilation errors abort the
#     run before any test executes.
#   * Every test runs even if earlier ones fail; the script exits non-zero
#     when any test failed.
#   * Test binaries run with the repository root as CWD, because some tests
#     read files (e.g. VERSION) relative to it.
#
# Usage: scripts/run_tests.sh [extra fpm arguments, e.g. --flag "-std=f2008"]
# Requires bash >= 4.4 (mapfile and set -u-safe empty array expansions).

set -u -o pipefail

root_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root_dir" || exit 1

# Arguments forwarded verbatim to `fpm test --list` (build flags etc.).
fpm_args=("$@")

# Per-test wall-clock limit in seconds; a hung test is reported as a failure.
TEST_TIMEOUT="${TEST_TIMEOUT:-300}"
timeout_cmd=()
if command -v timeout >/dev/null 2>&1; then
    timeout_cmd=(timeout "$TEST_TIMEOUT")
fi

# Color only on a terminal so redirected or CI logs stay plain text.
if [ -t 1 ]; then
    green=$'\e[32m' red=$'\e[31m' bold=$'\e[1m' reset=$'\e[0m'
else
    green='' red='' bold='' reset=''
fi

# --- Build + discovery --------------------------------------------------------
# On fpm 0.12 the two halves must be driven apart:
#   * `fpm test --list` prints the discovered test names (a "Matched names:"
#     header followed by a whitespace-separated table) but does NOT link the
#     test executables;
#   * `fpm test --runner true` builds and links every test executable while
#     the `true` runner intercepts execution, so no test actually runs (no
#     expected fail-fast noise) and a compilation error still fails it.
# Build chatter goes to temp logs and is replayed only when a step fails.
runner_log="$(mktemp)"
list_file="$(mktemp)"
trap 'rm -f "$runner_log" "$list_file"' EXIT

if ! fpm test "${fpm_args[@]}" --runner true >"$runner_log" 2>&1; then
    cat "$runner_log" >&2
    echo "ERROR: fpm test build failed; aborting test run." >&2
    exit 1
fi

if ! fpm test "${fpm_args[@]}" --list >"$list_file" 2>&1; then
    cat "$list_file" >&2
    echo "ERROR: fpm test discovery failed; aborting test run." >&2
    exit 1
fi

mapfile -t tests < <(
    awk '/Matched names:/ { found = 1; next }
         found {
             for (i = 1; i <= NF; i++) {
                 if ($i ~ /^[[:alpha:]][[:alnum:]_]*$/) print $i
             }
         }' "$list_file" | sort -u
)

if [ "${#tests[@]}" -eq 0 ]; then
    echo "ERROR: no tests discovered by fpm (expected test/test<Name>.f90 programs)." >&2
    exit 1
fi

# Locate the executable fpm linked for a test: fpm 0.12 places each test
# binary directly at build/<config>/test/<name> (the sibling <name>.log files
# cannot match the exact path). Multiple build directories can exist (fpm
# keys them by compiler/flag configuration); the freshest matching file is
# the one the build step above just kept up to date.
find_test_binary() {
    local name="$1"
    find build -type f -path "*/test/${name}" -perm -u+x \
        -printf '%T@ %p\n' 2>/dev/null | sort -nr | head -n 1 | cut -d' ' -f2-
}

# --- Run every test, one line each --------------------------------------------
total=${#tests[@]}
width=${#total}
run=0
passed=0
failed_count=0
failed_list=""

for name in "${tests[@]}"; do
    run=$((run + 1))
    label=$(printf '[%*d/%d]' "$width" "$run" "$total")

    bin="$(find_test_binary "$name")"
    status=127
    out=""
    if [ -n "$bin" ]; then
        # Capture stdout AND stderr: expected fail-fast aborts of test child
        # processes inherit these fds, so their noise is captured here too.
        out="$("${timeout_cmd[@]}" "$bin" 2>&1)"
        status=$?
    fi

    if [ "$status" -eq 0 ]; then
        passed=$((passed + 1))
        printf '%s %sPASS%s %s\n' "$label" "$green" "$reset" "$name"
    else
        failed_count=$((failed_count + 1))
        failed_list+="  - ${name}"$'\n'
        if [ "$status" -eq 124 ] || [ "$status" -eq 137 ]; then
            printf '%s %sFAIL%s %s (timed out after %ss)\n' \
                "$label" "$red" "$reset" "$name" "$TEST_TIMEOUT"
        elif [ "$status" -eq 127 ]; then
            printf '%s %sFAIL%s %s (no test executable found under build/)\n' \
                "$label" "$red" "$reset" "$name"
        else
            printf '%s %sFAIL%s %s (exit status %d)\n' \
                "$label" "$red" "$reset" "$name" "$status"
        fi
        # Replay the captured diagnostics only for a genuine failure.
        printf '    ---- captured output ----\n'
        printf '%s\n' "$out" | sed 's/^/    | /'
        printf '    -------------------------\n'
    fi
done

# --- Summary -------------------------------------------------------------------
echo
if [ "$failed_count" -eq 0 ]; then
    printf '%sRESULT: all %d tests passed%s\n' "$bold" "$total" "$reset"
    exit 0
fi
printf '%sRESULT: %d/%d tests passed, %d failed%s\n' \
    "$bold" "$passed" "$total" "$failed_count" "$reset"
printf 'Failed tests:\n%s' "$failed_list"
exit 1
