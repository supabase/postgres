#!/usr/bin/env bash
set -euo pipefail

initiate=${1:-ansible/files/admin_api_scripts/pg_upgrade_scripts/initiate.sh}

installer=$(sed -nE 's/^[[:space:]]*--extra-conf "(.*)"( \\)?$/\1/p' "$initiate" | sort)
official=$(awk '/<<EXTRA_NIX_CONF$/ {f=1; next} /^EXTRA_NIX_CONF$/ {f=0} f' "$initiate" | sort)

[ -n "$installer" ] || {
	echo "FAIL: no --extra-conf lines found in $initiate" >&2
	exit 1
}
[ -n "$official" ] || {
	echo "FAIL: no EXTRA_NIX_CONF heredoc found in $initiate" >&2
	exit 1
}

if ! diff <(echo "$installer") <(echo "$official"); then
	echo "FAIL: the nix-installer and official-installer branches write different nix.conf settings" >&2
	exit 1
fi

if grep -v '^extra-' <<<"$installer"; then
	echo "FAIL: settings above must use the extra- form so they add to the installer defaults" >&2
	exit 1
fi

echo "ok: both installer branches write the same extra- settings"
