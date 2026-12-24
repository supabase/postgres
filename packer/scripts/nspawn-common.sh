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
	# KillMode=mixed makes systemctl stop send SIGTERM only to nspawn, which then powers off the container cleanly.
	# The default sends SIGTERM to every process in the container too.
	# The container's systemd takes SIGTERM as a request to re-execute itself, so the shutdown can hang until the stop times out.
	# systemd's own systemd-nspawn@.service uses KillMode=mixed for the same reason.
	# --console=read-only copies the container's console to the unit's output, which goes to the journal.
	# It never reads input, so nothing can type into the container.
	# nspawn mounts a tmpfs over /tmp by default, which would hide the build partition.
	# The service doesn't inherit our environment, so we turn that off with --setenv.
	# The last argument goes to the container's init.
	# It masks the EC2 hibernation agent, which waits 90 seconds for a metadata service that a container doesn't have.
	# The mask lasts only for this boot, so the unit stays enabled in the image.
	# systemd-run only says that the unit failed, so print why.
	if ! systemd-run --unit="$machine" --service-type=notify \
		--property=TimeoutStartSec=5min --property=KillMode=mixed \
		--setenv=SYSTEMD_NSPAWN_TMPFS_TMP=0 \
		systemd-nspawn --boot --notify-ready=yes --keep-unit --console=read-only \
		--directory="$root" --machine="$machine" \
		"$@" \
		systemd.mask=hibinit-agent.service systemd.show_status=yes; then
		journalctl --all --unit="$machine" --no-pager --lines=50 >&2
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
	local start=$SECONDS
	echo "=== Container $1 before stopping" >&2
	stat --file-system --format=%T /sys/fs/cgroup >&2 || true
	systemd-cgls --no-pager --unit "$1" >&2 || true
	systemctl stop "$1"
	echo "=== Container $1 took $((SECONDS - start))s to stop" >&2
	systemctl status --no-pager --lines=0 "$1" >&2 || true
	systemd-cgls --no-pager --unit "$1" >&2 || true
	journalctl --all --unit="$1" --no-pager --lines=150 >&2 || true

	# systemctl stop succeeds even when systemd had to kill the container, so check how it stopped
	local result status
	result=$(systemctl show --property=Result --value "$1")
	status=$(systemctl show --property=ExecMainStatus --value "$1")
	# A failed unit stays loaded and keeps its name until we reset it
	systemctl reset-failed "$1" 2>/dev/null || true
	if [[ $result != success ]]; then
		echo "Container $1 did not stop cleanly: result $result, nspawn exit status $status" >&2
		journalctl --all --unit="$1" --no-pager --lines=50 >&2
		return 1
	fi
}

# Make the kernel's partitions on a loop device match the image's partition table.
# Some kernels can't read GPT, like the one on the Blacksmith CI runners.
# They see only the protective MBR, as one partition covering the whole disk.
# partx reads the table itself and tells the kernel where each partition is, so we only use it when the kernel got it wrong.
function sync_partitions {
	local disk=$1 name=${1#/dev/} nr start sectors part mismatch=false
	udevadm settle
	while read -r nr start sectors; do
		part=/sys/class/block/${name}p$nr
		if [[ ! -e $part || $(<"$part/start") != "$start" || $(<"$part/size") != "$sectors" ]]; then
			mismatch=true
		fi
	done < <(partx --show --noheadings --output NR,START,SECTORS "$disk")
	if [[ $mismatch == true ]]; then
		echo "The kernel's partitions on $disk don't match its partition table, adding them with partx" >&2
		partx --delete "$disk"
		partx --add "$disk"
		udevadm settle
	fi
}

# Print the host kernel and tools, the loop device's sector sizes, the backing disk's, and what the kernel's partition scan found.
function print_loop_sectors {
	local disk=$1
	uname -a || true
	grep PRETTY_NAME /etc/os-release || true
	losetup --version || true
	grep -H . /sys/module/loop/parameters/* || true
	findmnt --target "$(losetup --list --noheadings --output BACK-FILE "$disk")" || true
	losetup --list --output NAME,LOG-SEC,DIO,BACK-FILE "$disk" || true
	echo "blockdev --getss $disk: $(blockdev --getss "$disk") --getpbsz: $(blockdev --getpbsz "$disk")" || true
	lsblk --output NAME,LOG-SEC,PHY-SEC,SIZE,TYPE || true
	dmesg | grep -E "${disk#/dev/}|GPT" | tail -20 || true
}
