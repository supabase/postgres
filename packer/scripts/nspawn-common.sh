#!/usr/bin/env bash
#
# Helpers for building an image inside a systemd-nspawn container.
# Each function takes the container's name (the machine) as its first argument.

# Boot the container from the directory given as the third argument.
# Any more arguments (for example --bind) go to systemd-nspawn.
#
# Then write a chroot(8)-style wrapper called nspawn-exec to the directory given as the second argument, and add that directory to PATH.
# The wrapper runs a command inside the booted container, like "nspawn-exec <root> <command>".
# The root is ignored.
# It only exists so that Ansible's chroot connection can use this via ANSIBLE_CHROOT_EXE.
# When calling it yourself, pass a path that doesn't exist.
# We use nsenter because it leaves stdin, stdout, the exit code and the environment alone, which Ansible needs.
# The one exception is PATH, which the wrapper sets to the container's usual value.
# nsenter looks up the command in its own PATH after it enters the container, and the host's PATH (on NixOS, for example) has no /usr/bin.
function boot_container {
	local machine=$1 bin_dir=$2 root=$3 leader nsenter
	shift 3

	# nspawn --boot stays in the foreground until the container shuts down, so we run it as a background service.
	# With --service-type=notify and --notify-ready=yes, systemd-run returns only after the container has booted, so we don't need to poll.
	# stop_container can then stop the whole container with systemctl.
	# --keep-unit makes nspawn use this unit instead of creating its own.
	# --console=passive keeps the container's output in the journal.
	# nspawn mounts a tmpfs over /tmp by default, which would hide the build partition.
	# The service doesn't inherit our environment, so we turn that off with --setenv.
	# The last argument goes to the container's init.
	# It masks the EC2 hibernation agent, which waits 90 seconds for a metadata service that a container doesn't have.
	# The mask lasts only for this boot, so the unit stays enabled in the image.
	# grub-probe and blkid read the udev database, but CI runners without udev don't have one.
	local udev=()
	if [[ -d /run/udev ]]; then
		udev=(--bind-ro=/run/udev)
	fi
	# systemd-run only says that the unit failed, so print why.
	if ! systemd-run --unit="$machine" --service-type=notify \
		--property=TimeoutStartSec=5min \
		--setenv=SYSTEMD_NSPAWN_TMPFS_TMP=0 \
		systemd-nspawn --boot --notify-ready=yes --keep-unit --console=passive \
		--directory="$root" --machine="$machine" \
		"${udev[@]}" "$@" \
		systemd.mask=hibinit-agent.service; then
		journalctl --unit="$machine" --no-pager --lines=50 >&2
		return 1
	fi

	# The container's init PID doesn't change, so we look it up once and write it into the script.
	leader=$(machinectl show "$machine" --property=Leader --value)
	# The wrapper changes PATH before it runs nsenter, so it needs nsenter's full path.
	nsenter=$(command -v nsenter)
	mkdir -p "$bin_dir"
	cat >"$bin_dir/nspawn-exec" <<-EOF
		#!/usr/bin/env bash
		shift
		export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
		exec $nsenter --target "$leader" --all --root --wd -- "\$@"
	EOF
	chmod +x "$bin_dir/nspawn-exec"
	if [[ :$PATH: != *":$bin_dir:"* ]]; then
		PATH=$bin_dir:$PATH
	fi
}

# nspawn turns SIGTERM into a clean poweroff of the container
function stop_container {
	systemctl stop "$1"
}

# Make the /dev nodes for a loop device's partitions match the partitions the kernel has.
# Normally udev does this, but some CI runners have no udev.
# There the nodes can be missing, or left over from an earlier loop device and point at the wrong partition.
function sync_partition_nodes {
	local disk=$1 name node part dev
	name=${disk#/dev/}
	udevadm settle
	for node in "$disk"p*; do
		if [[ -e $node && ! -e /sys/class/block/${node#/dev/} ]]; then
			rm -f "$node"
		fi
	done
	for part in /sys/class/block/"$name"/"$name"p*; do
		[[ -e $part ]] || continue
		dev=$(<"$part/dev")
		node=/dev/${part##*/}
		if [[ ! -b $node || $(stat --format='%Hr:%Lr' "$node") != "$dev" ]]; then
			rm -f "$node"
			mknod "$node" b "${dev%:*}" "${dev#*:}"
		fi
	done
}
