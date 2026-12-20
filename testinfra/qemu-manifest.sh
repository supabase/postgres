#!/usr/bin/env bash
# Write a manifest of a built qemu disk image to a file, in the same format as manifest-snapshot.sh.
# Usage: qemu-manifest.sh <disk image> <output file>
# Run it as root.
# It mounts the image read-only, so nothing in it changes.
set -euo pipefail

image=$1
output=$2
here=$(cd "$(dirname "$0")" && pwd)

# The raw copy goes next to the image, on the same disk, because /tmp can be a small RAM disk.
tmp=$(mktemp -d "$(dirname "$image")/manifest-XXXXXX")
loop=
cleanup() {
	umount --recursive "$tmp/root" 2>/dev/null || true
	[[ -n $loop ]] && losetup --detach "$loop"
	rm -rf "$tmp"
}
trap cleanup EXIT

# A qcow2 can't be mounted directly, so convert it to a raw file first.
# The file is sparse, so it takes little space.
qemu-img convert -O raw "$image" "$tmp/disk.raw"
# Attach it the way build-qemu-image does.
# The mounts below are read-only, so the manifest run changes nothing in the copy.
loop=$(losetup --find --show --partscan "$tmp/disk.raw")
# The CI runners' kernel can't read GPT, so fix up the partitions the same way the build does
# shellcheck source=packer/scripts/nspawn-common.sh
source "$here/../packer/scripts/nspawn-common.sh"
sync_partitions "$loop"

# Mount the root partition, then the partitions that the image's fstab mounts by label (boot and EFI), shallowest first.
mkdir "$tmp/root"
mount -o ro,noload "${loop}p1" "$tmp/root"
declare -A part_by_label=()
for part in "$loop"p*; do
	label=$(blkid --match-tag LABEL --output value "$part" || true)
	if [[ -n $label ]]; then
		part_by_label[$label]=$part
	fi
done
while read -r mountpoint label; do
	mount -o ro "${part_by_label[$label]}" "$tmp/root$mountpoint"
done < <(awk '$1 ~ /^LABEL=/ && $2 != "/" { sub(/^LABEL=/, "", $1); print length($2), $2, $1 }' "$tmp/root/etc/fstab" | sort -n | cut -d' ' -f2-)

sh "$here/manifest-snapshot.sh" "$tmp/root" >"$output"
