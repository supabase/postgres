#!/usr/bin/env bash
set -euo pipefail

DEVICE=${1:-}
MOUNT_POINT=${2:-}

if [[ -z $DEVICE || -z $MOUNT_POINT ]]; then
	echo "Usage: $0 <device> <mount_point>"
	echo "Example: sudo ./mount-volume.sh /dev/nvme1n1 /data/150008"
	logger "Usage: $0 <device> <mount_point>"
	logger "Example: sudo ./mount-volume.sh /dev/nvme1n1 /data/150008"
	exit 1
fi

OWNER="postgres:postgres"
PERMISSIONS="750"
FSTYPE="ext4"
MOUNT_OPTS="defaults"
FSTAB_FILE="/etc/fstab"
TIMEOUT=60
INTERVAL=2
ELAPSED=0
LOGGER_TAG="mount-volume"

# --- Helper function for echo + logger ---
log() {
	echo "$1"
	logger -t "$LOGGER_TAG" "$1"
}

log "Starting mount procedure for device $DEVICE → $MOUNT_POINT"

# --- Wait for block device ---
log "Waiting for block device $DEVICE to become available..."
while true; do
	if [ -b "$DEVICE" ]; then
		if blkid "$DEVICE" >/dev/null 2>&1 || true; then
			log "$DEVICE is ready"
			break
		fi
	fi

	ELAPSED=$((ELAPSED + INTERVAL))
	if [ $ELAPSED -ge $TIMEOUT ]; then
		log "Error: $DEVICE did not become ready after $TIMEOUT seconds"
		exit 3
	fi

	sleep $INTERVAL
done

# --- Validate device ---
if [ ! -b "$DEVICE" ]; then
	log "Error: Block device '$DEVICE' does not exist."
	exit 2
fi

has_fstab_entry() {
	awk -v mp="$MOUNT_POINT" '$1 !~ /^#/ && $2 == mp { found = 1 } END { exit !found }' "$FSTAB_FILE"
}

# --- Safety: refuse to mount over non-empty directory ---
# A mount point already in fstab (the image's own /data) can hold files written to the root
# volume while its data volume was absent; those are not data worth protecting.
mkdir -p "$MOUNT_POINT"
if [ "$(ls -A "$MOUNT_POINT" 2>/dev/null)" ]; then
	if ! mountpoint -q "$MOUNT_POINT" && ! has_fstab_entry; then
		log "Error: Mount point $MOUNT_POINT is not empty. Aborting to protect existing data."
		exit 4
	fi
fi

# --- Format if needed ---
# Only blkid's "nothing found" exit status (2) means the device is blank. Any other failure
# is not proof of that, and formatting could destroy an existing data volume.
BLKID_STATUS=0
blkid "$DEVICE" >/dev/null 2>&1 || BLKID_STATUS=$?
if [ "$BLKID_STATUS" -eq 0 ]; then
	log "$DEVICE already has a filesystem — skipping format."
elif [ "$BLKID_STATUS" -eq 2 ]; then
	log "Device $DEVICE appears unformatted. Formatting as $FSTYPE..."
	mkfs."$FSTYPE" -F "$DEVICE"
else
	log "Error: blkid failed on $DEVICE with status $BLKID_STATUS. Refusing to format."
	exit 5
fi

# --- Filesystem check ---
if ! mountpoint -q "$MOUNT_POINT"; then
	log "Running e2fsck check on $DEVICE"
	e2fsck -pf "$DEVICE" || log "Warning: e2fsck returned non-zero exit code"
fi

# --- Mount ---
if ! mountpoint -q "$MOUNT_POINT"; then
	log "Mounting $DEVICE to $MOUNT_POINT"
	mount -t "$FSTYPE" -o "$MOUNT_OPTS" "$DEVICE" "$MOUNT_POINT"
else
	log "$MOUNT_POINT is already mounted"
fi

# --- Ownership and permissions ---
log "Setting ownership and permissions on $MOUNT_POINT"
chown "$OWNER" "$MOUNT_POINT"
chmod "$PERMISSIONS" "$MOUNT_POINT"

# --- Persist in /etc/fstab ---
UUID=$(blkid -s UUID -o value "$DEVICE")
FSTAB_LINE="UUID=$UUID  $MOUNT_POINT  $FSTYPE  $MOUNT_OPTS  0  2"

if grep -q "$UUID" "$FSTAB_FILE"; then
	log "UUID $UUID already in $FSTAB_FILE — skipping"
elif has_fstab_entry; then
	# A second line for the same mount point would be ignored at the next boot, leaving it unmounted.
	log "Pointing the existing $MOUNT_POINT entry in $FSTAB_FILE at UUID $UUID"
	FSTAB_TMP=$(mktemp "$FSTAB_FILE.XXXXXX")
	awk -v mp="$MOUNT_POINT" -v src="UUID=$UUID" '$1 !~ /^#/ && $2 == mp { $1 = src } { print }' "$FSTAB_FILE" >"$FSTAB_TMP"
	chmod --reference="$FSTAB_FILE" "$FSTAB_TMP"
	mv "$FSTAB_TMP" "$FSTAB_FILE"
else
	log "Adding $FSTAB_LINE to $FSTAB_FILE"
	echo "$FSTAB_LINE" >>"$FSTAB_FILE"
fi

log "Mounted $DEVICE at $MOUNT_POINT with owner=$OWNER and mode=$PERMISSIONS"
