#!/usr/bin/env bash
#
# Run one phase of the continuity suite against a database.
#   run.sh <setup|populate|verify|touch|exercise|teardown|before-major-N> [case ...]
#
# Connection comes from libpq environment variables (PGHOST, PGPORT, PGUSER, ...).
# Prints "ok" or "not ok" (plus the error) per file.
# Runs all cases, if none are provided. Exit 1 if any file failed.

set -u

usage() {
	echo "usage: $0 {setup|populate|verify|touch|exercise|teardown|before-major-N} [CASE ...]" >&2
	exit 2
}

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd) || exit 2

PHASE=${1:-}
shift
CASES=("$@")
# Force ASSERTs on; appended last so it wins over a caller-supplied setting.
export PGOPTIONS="${PGOPTIONS:+$PGOPTIONS }-c plpgsql.check_asserts=on"

## Validate inputs

case "$PHASE" in
setup | populate | verify | touch | exercise | teardown) ;;
before-major-*)
	# N is the major being upgraded to, e.g. before-major-17
	[[ $PHASE =~ ^before-major-[0-9]+$ ]] || {
		echo "unknown phase: '$PHASE'" >&2
		usage
	}
	;;
*)
	echo "unknown phase: '$PHASE'" >&2
	usage
	;;
esac

# Run all, when none are explicitly provided
if [ ${#CASES[@]} -eq 0 ]; then
	for dir in "$SCRIPT_DIR"/cases/*/; do CASES+=("$(basename "$dir")"); done
fi

## Run

fail=0
for name in "${CASES[@]}"; do
	[ -d "$SCRIPT_DIR/cases/$name" ] || {
		echo "unknown case: $name" >&2
		exit 2
	}
	file="$SCRIPT_DIR/cases/$name/$PHASE.sql"
	[ -f "$file" ] || continue

	if out=$(psql -X -q -At -v ON_ERROR_STOP=1 -f "$file" 2>&1); then
		echo "ok     $name/$PHASE"
	else
		echo "not ok $name/$PHASE"
		printf '%s\n' "$out" | sed 's/^/    /'
		fail=1
	fi
done
exit $fail
