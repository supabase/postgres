#!/usr/bin/env bash
set -euo pipefail

# Takes the files a PR changed and refreshes the hashes or checksums in them.
# Run it from the repo root, for example: nix run .#rehash -- nix/pgbouncer.nix
# The renovate-rehash workflow runs it on Renovate PRs.
#
# An extension file whose upstreamLatestVersion changed gets the new release added to nix/ext/versions.json.
# An extension file is a .nix file under nix/ext.
# Its pname is the extension's key in versions.json.
# Any other changed .nix file is a package definition by default.
# The file name gives the package name: nix/packages/pg-backrest.nix is the package pg-backrest.
# We run nix-update on that package, and skip the file if there is no such package.
# The table at the bottom lists the files that need something else.
# The first word of an entry is the command and the rest are its arguments.
# A file that is neither in the table nor a .nix file is ignored.

# Refreshes the source hash of each flake attribute and keeps its version.
# @system@ in an attribute is replaced with the current system, like x86_64-linux.
nix_update() {
	local attr system
	system=$(nix eval --raw --impure --expr builtins.currentSystem)
	for attr in "$@"; do
		nix-update --flake --version=skip "${attr//@system@/$system}"
	done
}

# Refreshes the source hash of the package named like the file $1, if there is one.
nix_update_by_file_name() {
	local name
	name=$(basename "$1" .nix)
	if ! nix eval --raw ".#$name.name" >/dev/null 2>&1; then
		echo "Skipping $1: there is no package named $name." >&2
		return 0
	fi
	nix_update "$name"
}

# Refreshes the hashes of the tzdata and tzcode tarballs in nix/nixpkgs.nix.
# It reads the version from the overlay and writes each hash on the line after its URL.
rehash_tzdata() {
	local version kind sri
	version=$(sed -En 's/^ *version = "([^"]*)";.*/\1/p' nix/nixpkgs.nix | head -n 1)
	for kind in tzdata tzcode; do
		sri=$(nix-hash --to-sri --type sha256 "$(nix-prefetch-url --type sha256 "https://data.iana.org/time-zones/releases/$kind$version.tar.gz")")
		echo "$kind$version -> $sri" >&2
		sed -Ei "/releases\/$kind\\\$\{version\}/{n;s|sha256-[^\"]*|$sri|}" nix/nixpkgs.nix
	done
}

# Refreshes the Nix installer checksum in ansible/files/nix_installer/version.env.
# Renovate bumps NIX_VERSION there. initiate.sh keeps its own copy of the pin
# because it runs on customer instances, so we update it here too.
rehash_nix_installer() {
	local dir=ansible/files/nix_installer
	local initiate=ansible/files/admin_api_scripts/pg_upgrade_scripts/initiate.sh
	local NIX_VERSION sha
	# shellcheck source=/dev/null
	. "$dir/version.env"
	sha=$(curl -fsSL "https://releases.nixos.org/nix/nix-$NIX_VERSION/install" | sha256sum | cut -d' ' -f1)
	echo "nix $NIX_VERSION -> $sha" >&2
	sed -Ei "s|^NIX_INSTALLER_SHA256=.*|NIX_INSTALLER_SHA256=$sha|" "$dir/version.env"
	sed -Ei \
		-e "s|^NIX_VERSION=.*|NIX_VERSION=\"$NIX_VERSION\"|" \
		-e "s|^NIX_OFFICIAL_INSTALLER_SHA256=.*|NIX_OFFICIAL_INSTALLER_SHA256=\"$sha\"|" "$initiate"
}

# Refreshes the checksums in ansible/vars.yml for each *_release line the PR changed.
# BASE_REF is the PR's base branch.
rehash_ansible_artifacts() {
	local changed name version
	changed=$(git diff -U0 "origin/${BASE_REF:?}...HEAD" -- ansible/vars.yml | sed -En 's/^\+([a-z_]*)_release: *"?([^" #]*).*/\1 \2/p')
	while read -r name version; do
		[[ -n $name ]] || continue
		echo "$name $version" >&2
		nix run .#update-ansible-artifacts -- "$name" "$version"
	done <<<"$changed"
}

# Succeeds if $1 is an extension file and the PR changed an upstreamLatestVersion line in it.
# BASE_REF is the PR's base branch.
is_ext_version_bump() {
	local diff
	[[ $1 == nix/ext/*.nix ]] || return 1
	diff=$(git diff -U0 "origin/${BASE_REF:?}...HEAD" -- "$1")
	grep -Eq '^\+\s*upstreamLatestVersion\w* = ' <<<"$diff"
}

if false; then
	# just here to quiet down some not-so-smart editor tooling
	false
	rehash_ansible_artifacts
	rehash_nix_installer
	rehash_tzdata
	is_ext_version_bump non-existent
	nix_update_by_file_name non-existent
	exit 1
fi

# Files whose name does not give the package, or that need a different command.
declare -A table=(
	['ansible/files/nix_installer/version.env']=rehash_nix_installer
	['ansible/vars.yml']=rehash_ansible_artifacts
	['nix/ext/pgroonga/groonga.nix']='nix_update supabase-groonga'
	['nix/ext/supautils.nix']='nix_update legacyPackages.@system@.psql_17.exts.supautils'
	['nix/nixpkgs.nix']=rehash_tzdata
	['nix/packages/supascan.nix']='nix_update supascan goss'
	['nix/packages/wal-g.nix']='nix_update wal-g-2 wal-g-3'
)

# Add new extension releases to versions.json first, all in one call.
# Until versions.json agrees with every upstreamLatestVersion, no extension evaluates.
# That would also break the other commands below that evaluate an extension.
ext_files=()
other_files=()
for file in "$@"; do
	if [[ -z ${table[$file]:-} ]] && is_ext_version_bump "$file"; then
		ext_files+=("$file")
	else
		other_files+=("$file")
	fi
done

if ((${#ext_files[@]} > 0)); then
	[[ ${GITHUB_ACTIONS:-} == true ]] && echo "::group::${ext_files[*]}"
	add-ext-version "${ext_files[@]}"
	[[ ${GITHUB_ACTIONS:-} == true ]] && echo "::endgroup::"
fi

for file in "${other_files[@]}"; do
	if [[ -n ${table[$file]:-} ]]; then
		read -ra command <<<"${table[$file]}"
	elif [[ $file == *.nix ]]; then
		command=(nix_update_by_file_name "$file")
	else
		continue
	fi

	[[ ${GITHUB_ACTIONS:-} == true ]] && echo "::group::$file"

	"${command[@]}"

	[[ ${GITHUB_ACTIONS:-} == true ]] && echo "::endgroup::"

done

exit 0 # so we don't return !0 when not running under GHA last iter
