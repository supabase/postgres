#!/usr/bin/env bash
#
# Check that case(s)' phase files obey the contract
#   conform.sh [case ...]
#
# Connection comes from libpq environment variables (PGHOST, PGPORT, PGUSER, ...).
# CONFORM_CONCURRENCY (default 3) controls exercise parallelism.
# Checks all cases, if none are provided. Teardowns always run afterward.
# Exit codes: 0 all conform, 1 some case failed, 2 unknown case or bad setting.

set -u

CONFORM_CONCURRENCY=${CONFORM_CONCURRENCY:-3}

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd) || exit 2
RUN_SH="$SCRIPT_DIR/run.sh"

## Validate inputs

CASES=("$@")
if [ ${#CASES[@]} -eq 0 ]; then
	for d in "$SCRIPT_DIR"/cases/*/; do CASES+=("$(basename "$d")"); done
fi
for c in "${CASES[@]}"; do
	[ -d "$SCRIPT_DIR/cases/$c" ] || {
		echo "unknown case: $c" >&2
		exit 2
	}
done

case "$CONFORM_CONCURRENCY" in
'' | *[!0-9]* | 0)
	echo "CONFORM_CONCURRENCY must be a positive integer" >&2
	exit 2
	;;
esac

## Helpers

TMP_DIR=$(mktemp -d) || exit 2
trap 'rm -rf "$TMP_DIR"' EXIT

has_file() { [ -f "$SCRIPT_DIR/cases/$1/$2.sql" ]; }

fail() {
	local c=$1 reason=$2 detail=${3:-}

	echo "conform $c: FAIL at step '$reason'"
	[ -z "$detail" ] || printf '%s\n' "$detail" | sed 's/^/    /'
	return 1
}

expect() {
	local want=$1 c=$2 phase=$3 context=${4:-}
	local out rc

	# "expect fail ..." must handle a missing phase file
	has_file "$c" "$phase" || return 0

	out=$(bash "$RUN_SH" "$phase" "$c" 2>&1)
	rc=$?

	case "$want-$rc" in
	pass-0 | fail-1) return 0 ;;
	fail-0 | pass-1) fail "$c" "$phase must $want${context:+ ($context)} - it did not" "$out" ;;
	*) fail "$c" "$phase (run.sh itself errored with exit $rc)" "$out" ;;
	esac
}

# concurrently runs CONFORM_CONCURRENCY copies of expect at once.
concurrently() {
	local want=$1 c=$2 phase=$3 context=${4:-}
	local copy pid pids=() failed=0

	# Run N times asynchronously
	for ((copy = 1; copy <= CONFORM_CONCURRENCY; copy++)); do
		expect "$want" "$c" "$phase" "${context:+$context, }$CONFORM_CONCURRENCY copies at once" \
			>"$TMP_DIR/copy.$copy" 2>&1 &
		pids+=($!)
	done

	# Wait and cat all reports on expect violation
	for pid in "${pids[@]}"; do
		wait "$pid" || failed=1
	done
	[ $failed -eq 0 ] || {
		cat "$TMP_DIR"/copy.*
		return 1
	}
}

check_case() {
	local c=$1

	# Check required files
	if has_file "$c" verify || has_file "$c" touch; then
		if ! has_file "$c" setup || ! has_file "$c" populate; then
			fail "$c" "verify/touch need setup and populate"
			return 1
		fi
	fi
	if has_file "$c" setup && ! has_file "$c" teardown; then
		fail "$c" "setup needs teardown"
		return 1
	fi

	# Check phase file contract
	expect pass "$c" teardown "clean slate" || return 1
	expect fail "$c" verify "nothing is set up yet" || return 1
	expect pass "$c" setup || return 1
	expect fail "$c" verify "set up but not populated" || return 1
	expect pass "$c" populate || return 1
	expect pass "$c" verify "after populate" || return 1
	expect pass "$c" touch || return 1
	expect pass "$c" verify "touch must leave the populated state unchanged" || return 1
	expect pass "$c" exercise || return 1
	concurrently pass "$c" exercise || return 1
	expect pass "$c" verify "exercise must not disturb it" || return 1
	expect pass "$c" teardown || return 1
	expect pass "$c" teardown "safe to run twice" || return 1
	expect fail "$c" verify "torn down" || return 1
	expect pass "$c" setup "set up again after teardown" || return 1
	expect pass "$c" populate "populate again after teardown" || return 1
	expect pass "$c" verify "verify second cycle" || return 1
	expect pass "$c" teardown "teardown second cycle" || return 1
}

## Run

case_failures=0
for c in "${CASES[@]}"; do
	if check_case "$c"; then
		echo "conform $c: ok"
	else
		case_failures=$((case_failures + 1))
	fi
	# Always end with a teardown, even when the case failed part-way.
	bash "$RUN_SH" teardown "$c" >/dev/null 2>&1 || echo "conform $c: final teardown failed" >&2
done

echo "conform: $((${#CASES[@]} - case_failures)) of ${#CASES[@]} case(s) conform"
[ $case_failures -eq 0 ]
