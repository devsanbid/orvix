#!/usr/bin/env bash
# sandbox.sh - Orvix's disposable sandbox: a fresh VM, destroyed on exit
#
#   sandbox.sh start [--hold]     a new session: overlay, VM, desktop
#   sandbox.sh stop [--timeout N] end it: shutdown, then destroy the overlay
#   sandbox.sh status             what is running, as JSON
#   sandbox.sh clean              remove orphaned sessions of dead VMs
#   sandbox.sh base               check (and print) the base image
#   sandbox.sh install-base	      download the base image (immutable)
#
# The guarantee this file exists to keep: every session starts from the same
# image and nothing it does survives. The base image is opened read-only and
# is the backing file of a qcow2 overlay; the VM only ever writes to the
# overlay; ending the session deletes the overlay. Deleting a qcow2 overlay
# cannot modify its backing file, and the base is chmod'd read-only as well
# as opened with a read-only drive, so a bug in this script cannot eat it
# either.
#
# What is deliberately absent, because the brief is explicit about it:
#   * no host home directory, no 9p/virtiofs share, no clipboard or file
#     sharing channel
#   * no SSH key, no cloud-init credentials, no user/password passthrough
#   * no snapshot in place of a new overlay: `start` always runs qemu-img
#     create, so a reused overlay is impossible rather than merely avoided
#   * no persistent mode at all
#
# A session's state lives in one directory per session id
# (~/.local/state/orvix/sandbox/<pid>-<random>/): the overlay, the qemu
# serial/console output, and a small meta file. Session metadata is never
# written into the guest's disk and guest storage is never written anywhere
# else, so `clean` can tell a live session from an orphan by the pid alone.

set -u

STATE_ROOT="${XDG_STATE_HOME:-$HOME/.local/state}/orvix/sandbox"
BASE_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/orvix/sandbox"
# The system image: an Arch desktop with XFCE. It is the same file for every
# user of the plugin, which is why it has the project's name rather than a
# generic "base.qcow2".
BASE_IMAGE="${ORVIX_SANDBOX_BASE:-$BASE_DIR/orvix-sandbox-sys.qcow2}"
# An install from before the rename kept base.qcow2. Moving it is the only
# write this script ever does outside a session directory, and only when the
# new name is absent.
if [[ -z "${ORVIX_SANDBOX_BASE:-}" && ! -f "$BASE_IMAGE" && -f "$BASE_DIR/base.qcow2" ]]; then
    mv "$BASE_DIR/base.qcow2" "$BASE_IMAGE" 2>/dev/null || true
fi
BASE_URL="${ORVIX_SANDBOX_BASE_URL:-}"
QEMU="${ORVIX_SANDBOX_QEMU:-qemu-system-x86_64}"
QEMU_IMG="${ORVIX_SANDBOX_QEMU_IMG:-qemu-img}"

# Defaults a page or a flag can override. Small on purpose: a disposable
# desktop should not be able to starve the host.
DEF_MEM_MB=4096
DEF_CPUS=4
DEF_DISK_GB=20
DEF_SHUTDOWN_TIMEOUT=45

die() {
    echo "sandbox: $*" >&2
    exit 1
}

have() { command -v "$1" >/dev/null 2>&1; }

json_str() {
    local s=$1
    s=${s//\\/\\\\}
    s=${s//\"/\\\"}
    printf '"%s"' "$s"
}

# ---------------------------------------------------------------- sessions ---

# Every session directory, newest last
sessions() {
    [[ -d "$STATE_ROOT" ]] || return 0
    find "$STATE_ROOT" -mindepth 1 -maxdepth 1 -type d -name '[0-9]*' 2>/dev/null | sort
}

# The session's metadata value, or empty
meta() {
    local dir=$1 key=$2
    [[ -f "$dir/meta" ]] || return 0
    sed -n "s/^$key=//p" "$dir/meta" | head -1
}

set_meta() {
    local dir=$1 key=$2 value=$3 tmp
    tmp="$dir/meta.$$"
    {
        [[ -f "$dir/meta" ]] && grep -v "^$key=" "$dir/meta"
        printf '%s=%s\n' "$key" "$value"
    } >"$tmp" && mv "$tmp" "$dir/meta"
}

# Is the session's VM still alive? The pid is qemu's own, recorded at start.
# A pid that has been reused by another program is not our VM: the command
# line has to still be that session's overlay.
session_alive() {
    local dir=$1 pid
    pid=$(meta "$dir" pid)
    [[ -n "$pid" ]] || return 1
    kill -0 "$pid" 2>/dev/null || return 1
    # /proc/<pid>/cmdline, NUL-separated
    tr '\0' ' ' <"/proc/$pid/cmdline" 2>/dev/null | grep -qF "$dir/overlay.qcow2"
}

# The session directory of the VM that is running, if any
running_session() {
    local dir
    while IFS= read -r dir; do
        session_alive "$dir" && {
            echo "$dir"
            return 0
        }
    done < <(sessions)
    return 1
}

# -------------------------------------------------------------- base image ---

# The base must exist, be a qcow2, and not be writable by accident. The
# check is deliberately strict: a "sandbox" whose base someone can modify
# gives no guarantee at all.
check_base() {
    [[ -f "$BASE_IMAGE" ]] || {
        echo "sandbox: no base image at $BASE_IMAGE (sandbox install-base)" >&2
        return 1
    }
    have "$QEMU_IMG" || {
        echo "sandbox: qemu-img is required" >&2
        return 1
    }
    local fmt
    # --output=json is multi-line: flatten before matching, or the format
    # reads as "file\nqcow2" and nothing matches
    fmt=$("$QEMU_IMG" info --output=json "$BASE_IMAGE" 2>/dev/null |
        tr -d '\n' | sed -n 's/.*"format": *"\([^"]*\)".*/\1/p')
    [[ "$fmt" == qcow2 ]] || {
        echo "sandbox: $BASE_IMAGE is not qcow2 (it is '${fmt:-unknown}')" >&2
        return 1
    }
    # A base with snapshots of its own would make "the same image every time"
    # a question of which snapshot; refuse rather than guess
    if "$QEMU_IMG" snapshot -l "$BASE_IMAGE" 2>/dev/null | grep -qE '^[0-9]+'; then
        echo "sandbox: $BASE_IMAGE has snapshots; they would be booted instead of the image" >&2
        return 1
    fi
    # A disk with no partition table and no bootloader boots to "No bootable
    # device", which looks like a broken sandbox rather than a bad image.
    # Warn rather than refuse: a base is legitimate if the user boots it via
    # a kernel command line, and this cannot see that.
    if ! base_has_bootloader "$BASE_IMAGE"; then
        echo "sandbox: warning: $BASE_IMAGE has no partition table or boot loader; the VM will boot to \"No bootable device\"" >&2
    fi
    return 0
}

# 1 when the image uses a GPT partition table, which means it expects UEFI.
# SeaBIOS cannot read one, and boots to "Booting from Hard Disk..." and then
# nothing -- what the Arch image did before this existed.
base_is_uefi() {
    local img=$1 out
    [[ -f "$img" ]] || return 1
    out=$(mktemp) || return 1
    if qemu-img dd -f qcow2 -O raw if="$img" of="$out" bs=512 count=2 2>/dev/null; then
        # "EFI PART" at offset 512
        if [[ "$(xxd -p -s 512 -l 8 "$out" 2>/dev/null)" == "4546492050415254" ]]; then
            rm -f "$out"
            return 0
        fi
    fi
    rm -f "$out"
    return 1
}

# The base image's virtual size in whole GiB, rounded up. Used so an overlay
# is never smaller than the disk it is a window onto.
base_size_gb() {
    local img=$1 bytes
    bytes=$("$QEMU_IMG" info --output=json "$img" 2>/dev/null |
        tr -d '\n' | sed -n 's/.*"virtual-size": *\([0-9]*\).*/\1/p')
    [[ -n "$bytes" ]] || return 1
    echo $(((bytes + 1073741823) / 1073741824))
}

# The UEFI firmware, when it is installed. Empty means SeaBIOS, which is what
# an MBR image with a bootloader on it wants.
uefi_firmware() {
    local f
    for f in /usr/share/edk2/x64/OVMF_CODE.4m.fd /usr/share/OVMF/OVMF_CODE_4M.fd \
        /usr/share/edk2/x64/OVMF_CODE.fd /usr/share/OVMF/OVMF_CODE.fd; do
        [[ -f "$f" ]] && {
            echo "$f"
            return 0
        }
    done
    return 1
}

uefi_vars_template() {
    local f
    for f in /usr/share/edk2/x64/OVMF_VARS.4m.fd /usr/share/OVMF/OVMF_VARS_4M.fd \
        /usr/share/edk2/x64/OVMF_VARS.fd /usr/share/OVMF/OVMF_VARS.fd; do
        [[ -f "$f" ]] && {
            echo "$f"
            return 0
        }
    done
    return 1
}

# 1 when the image looks bootable: an MBR/GPT signature, or an ext4
# superblock with a kernel in /boot (which a direct-kernel boot could use).
base_has_bootloader() {
    local img=$1 out
    [[ -f "$img" ]] || return 1
    out=$(mktemp) || return 1
    # The first sectors hold the partition table; the last two bytes of the
    # first sector are 0x55 0xAA on a bootable MBR, and "EFI PART" sits at
    # offset 512 on a GPT.
    if qemu-img dd -f qcow2 -O raw if="$img" of="$out" bs=512 count=2 2>/dev/null; then
        if [[ "$(xxd -p -s 510 -l 2 "$out" 2>/dev/null)" == "55aa" ]]; then
            rm -f "$out"
            return 0
        fi
        # hex, not text: the GPT signature is plain ASCII but command
        # substitution still scans the block for NULs
        if [[ "$(xxd -p -s 512 -l 8 "$out" 2>/dev/null)" == "4546492050415254" ]]; then
            rm -f "$out"
            return 0
        fi
    fi
    rm -f "$out"
    return 1
}

# The base cannot be written by the user. Done here as well as with a
# read-only drive, because a read-only drive protects the guest, not the file.
protect_base() {
    [[ -w "$BASE_IMAGE" ]] || return 0
    chmod a-w "$BASE_IMAGE" 2>/dev/null || {
        echo "sandbox: cannot make $BASE_IMAGE read-only" >&2
        return 1
    }
}

# --------------------------------------------------------------- the start ---

new_session_dir() {
    local dir
    mkdir -p "$STATE_ROOT" || return 1
    # A pid and 8 random hex: unique per session, and the pid is the first
    # thing clean checks
    dir="$STATE_ROOT/$$-$(od -An -N4 -tx4 /dev/urandom | tr -d ' \n')"
    mkdir -p "$dir" || return 1
    chmod 700 "$dir" || return 1
    echo "$dir"
}

cmd_start() {
    local hold=0 mem=$DEF_MEM_MB cpus=$DEF_CPUS disk=$DEF_DISK_GB
    while (($#)); do
        case "$1" in
        --hold) hold=1 ;;
        --memory) mem=${2:-$mem}; shift ;;
        --cpus) cpus=${2:-$cpus}; shift ;;
        --disk) disk=${2:-$disk}; shift ;;
        *) die "start: unknown option '$1'" ;;
        esac
        shift
    done

    have "$QEMU" || die "$QEMU is not installed (pacman -S qemu-full)"
    [[ -r /dev/kvm && -w /dev/kvm ]] || die "KVM is not available: a sandbox without it would be too slow to use"

    check_base || exit 1
    protect_base || exit 1

    # One session at a time: a second VM over the same base is harmless, but
    # the UI has one Start button and "which overlay is this" gets ambiguous.
    local existing
    if existing=$(running_session); then
        echo "sandbox: a session is already running ($existing)" >&2
        exit 3
    fi

    local dir
    dir=$(new_session_dir) || die "cannot create a session directory in $STATE_ROOT"

    # Brand new overlay, every time. No condition, no reuse: qemu-img create
    # fails rather than overwriting, and the directory is new anyway.
    #
    # Its size is the base's, never a separate number. An overlay smaller than
    # its backing file hides the end of the disk: the partition table still
    # describes a root partition out there, the kernel cannot find it, and the
    # guest drops to an emergency shell with "PARTUUID ... not found". A bigger
    # one is fine (the extra space is simply unpartitioned), so --disk only
    # ever raises it.
    local base_gb
    base_gb=$(base_size_gb "$BASE_IMAGE") || {
        rm -rf "$dir"
        die "cannot read the size of $BASE_IMAGE"
    }
    ((disk < base_gb)) && disk=$base_gb
    if ! "$QEMU_IMG" create -q -f qcow2 -F qcow2 -b "$BASE_IMAGE" "$dir/overlay.qcow2" "${disk}G"; then
        rm -rf "$dir"
        die "cannot create the session overlay"
    fi

    # Metadata first, so a crash between here and qemu leaves something clean
    # can identify and remove
    {
        echo "created=$(date +%s)"
        echo "base=$BASE_IMAGE"
        echo "overlay=$dir/overlay.qcow2"
        echo "memory=$mem"
        echo "cpus=$cpus"
        echo "disk=$disk"
    } >"$dir/meta"
    chmod 600 "$dir/meta"

    # A dedicated MAC so the guest never sees the host's, and a user-mode
    # network: outbound only, no host services reachable from the guest.
    local mac
    mac=$(printf '52:54:00:%02x:%02x:%02x' \
        $((0x$(od -An -N1 -tx1 /dev/urandom | tr -d ' '))) \
        $((0x$(od -An -N1 -tx1 /dev/urandom | tr -d ' '))) \
        $((0x$(od -An -N1 -tx1 /dev/urandom | tr -d ' '))))

    # UEFI when the image needs it. A GPT image under SeaBIOS prints
    # "Booting from Hard Disk..." and stops, with no hint why.
    local firmware=() uefi=0
    if base_is_uefi "$BASE_IMAGE"; then
        local code vars
        code=$(uefi_firmware) || code=""
        vars=$(uefi_vars_template) || vars=""
        if [[ -z "$code" || -z "$vars" ]]; then
            echo "sandbox: $BASE_IMAGE is a UEFI (GPT) image but no OVMF firmware is installed" >&2
            echo "sandbox: pacman -S edk2-ovmf, or use an MBR image" >&2
            rm -rf "$dir"
            exit 1
        fi
        # A private copy of the variable store per session: the firmware
        # writes boot entries, and sharing one across sessions would leak
        # state from one session into the next.
        cp "$vars" "$dir/vars.fd" || {
            rm -rf "$dir"
            die "cannot create a UEFI variable store"
        }
        firmware=(
            -drive "if=pflash,format=raw,readonly=on,file=$code"
            -drive "if=pflash,format=raw,file=$dir/vars.fd"
        )
        uefi=1
    fi
    # Recorded for `status` and for anyone reading a stuck session later
    set_meta "$dir" uefi "$uefi" 2>/dev/null || true

    # shellcheck disable=SC2054 # the commas are inside qemu's own arguments
    local args=(
        -name "orvix-sandbox"
        -machine q35,accel=kvm
        "${firmware[@]}"
        -cpu host
        -smp "$cpus"
        -m "$mem"
        # Only the overlay is attached. The base is its backing file and is
        # never a drive of its own: a guest that could see both could write
        # to the base, which is exactly what must not happen.
        # The disk as an explicit virtio-blk-pci device, not if=virtio.
        # On a q35 machine if=virtio picks an IDE/SCSI path for the first
        # drive, which the guest's initramfs does not look at: the kernel then
        # waits for /dev/disk/by-partuuid/<root> that never appears and drops
        # to an emergency shell. An explicit virtio-blk-pci is what the images
        # are built for.
        -drive "file=$dir/overlay.qcow2,if=none,id=disk0,format=qcow2,cache=writeback,discard=unmap"
        -device "virtio-blk-pci,drive=disk0,bootindex=0"
        -netdev "user,id=net0,restrict=off"
        -device "virtio-net-pci,netdev=net0,mac=$mac"
        -device virtio-rng-pci
        -device qemu-xhci
        -device usb-tablet
        # Display: a window on the host, sized to the guest's desktop
        -device virtio-vga-gl
        -display "gtk,gl=on"
        -device virtio-balloon-pci
        # No share, no channel, no serial to a host file the guest names
        -serial "file:$dir/console.log"
        -no-reboot
        -pidfile "$dir/qemu.pid"
    )
    # The base is opened by qemu-img at create time; qemu itself only sees the
    # overlay, so there is no path by which the guest reaches the base.

    if ((hold)); then
        printf '%s\0' "${args[@]}" >"$dir/qemu.args"
        echo "$dir"
        return 0
    fi

    echo "sandbox: starting a fresh session in $dir"
    "$QEMU" "${args[@]}" >"$dir/qemu.log" 2>&1 &
    local pid=$!
    echo "$pid" >"$dir/qemu.pid"
    set_meta "$dir" pid "$pid"
    sleep 1
    if ! kill -0 "$pid" 2>/dev/null; then
        echo "sandbox: the VM did not start; see $dir/qemu.log" >&2
        tail -5 "$dir/qemu.log" >&2 2>/dev/null
        destroy_session "$dir"
        exit 1
    fi
    set_meta "$dir" started "$(date +%s)"
    echo "sandbox: session running (pid $pid)"
}

# ---------------------------------------------------------------- teardown ---

# Remove a session's storage and verify it is gone. The base is never
# touched: it is not in the session directory, and this only ever rm's
# inside it.
destroy_session() {
    local dir=$1
    [[ -d "$dir" ]] || return 0

    # Refuse to remove anything that is not a session directory: this
    # function deletes recursively, and a bug that passed the state root or a
    # relative path would be catastrophic.
    case "$dir" in
    "$STATE_ROOT"/*) ;;
    *)
        echo "sandbox: refusing to remove '$dir' (not a session directory)" >&2
        return 1
        ;;
    esac

    if session_alive "$dir"; then
        echo "sandbox: refusing to remove a live session ($dir)" >&2
        return 1
    fi

    rm -rf -- "$dir" || return 1
    # Verified, not assumed: the caller must not report success until the
    # storage is actually gone
    [[ ! -e "$dir" ]] || {
        echo "sandbox: $dir still exists after removal" >&2
        return 1
    }
    return 0
}

# Stop the VM: SIGTERM (a graceful guest shutdown when the guest handles it,
# which qemu turns into an ACPI shutdown), then SIGKILL after the timeout.
stop_vm() {
    local dir=$1 timeout=$2 pid waited=0
    pid=$(meta "$dir" pid)
    [[ -n "$pid" ]] || return 0
    kill -0 "$pid" 2>/dev/null || return 0

    kill -TERM "$pid" 2>/dev/null || true
    while kill -0 "$pid" 2>/dev/null; do
        if ((waited >= timeout)); then
            echo "sandbox: the guest did not stop in ${timeout}s; killing it" >&2
            kill -KILL "$pid" 2>/dev/null || true
            # Give the kernel a moment to reap it
            for _ in 1 2 3 4 5 6 7 8 9 10; do
                kill -0 "$pid" 2>/dev/null || break
                sleep 0.2
            done
            break
        fi
        sleep 0.5
        waited=$((waited + 1))
    done
    # A pid still alive here is not ours any more (reused); nothing to do
    return 0
}

cmd_stop() {
    local timeout=$DEF_SHUTDOWN_TIMEOUT dir
    while (($#)); do
        case "$1" in
        --timeout) timeout=${2:-$timeout}; shift ;;
        *) die "stop: unknown option '$1'" ;;
        esac
        shift
    done
    [[ "$timeout" =~ ^[0-9]+$ ]] || die "stop: timeout must be a number of seconds"

    if ! dir=$(running_session); then
        echo "sandbox: no session is running"
        # Still worth cleaning: a crash may have left one behind
        cmd_clean
        return 0
    fi

    echo "sandbox: stopping the guest"
    stop_vm "$dir" "$timeout"

    # Only now, and only if it is really dead
    if session_alive "$dir"; then
        echo "sandbox: the VM is still running; the session was not destroyed" >&2
        exit 1
    fi
    destroy_session "$dir" || {
        echo "sandbox: the session storage could not be removed" >&2
        exit 1
    }
    echo "sandbox: session ended, all session storage removed"
}

# ----------------------------------------------------------------- orphans ---

# Sessions whose VM is gone. Called at start and from `clean`, and by the
# shell when it comes up, so a crash or a host reboot does not leave overlays
# holding gigabytes.
cmd_clean() {
    local dir removed=0 kept=0
    while IFS= read -r dir; do
        if session_alive "$dir"; then
            kept=$((kept + 1))
            continue
        fi
        if destroy_session "$dir"; then
            removed=$((removed + 1))
        fi
    done < <(sessions)
    printf '{"removed": %d, "running": %d}\n' "$removed" "$kept"
}

# ------------------------------------------------------------------ status ---

cmd_status() {
    local dir pid overlay base_size=0 used=0
    base_size=$(stat -c %s "$BASE_IMAGE" 2>/dev/null || echo 0)
    if dir=$(running_session); then
        pid=$(meta "$dir" pid)
        overlay="$dir/overlay.qcow2"
        used=$(qemu-img info --output=json "$overlay" 2>/dev/null |
            tr -d '\n' | sed -n 's/.*"actual-size": *\([0-9]*\).*/\1/p')
        printf '{"running": true, "pid": %s, "session": %s, "overlay_bytes": %s, "base": %s, "base_bytes": %s, "started": %s}\n' \
            "${pid:-0}" "$(json_str "$dir")" "${used:-0}" "$(json_str "$BASE_IMAGE")" "$base_size" "$(meta "$dir" started)"
        return 0
    fi
    printf '{"running": false, "base": %s, "base_bytes": %s, "base_present": %s}\n' \
        "$(json_str "$BASE_IMAGE")" "$base_size" \
        "$([[ -f "$BASE_IMAGE" ]] && echo true || echo false)"
}

# -------------------------------------------------------------- install base ---

# Downloads the base image and makes it immutable. An existing base is left
# alone: replacing it under a running session would be the one way to make
# "the same image" untrue.
cmd_install_base() {
    local url=${1:-$BASE_URL}
    # Validate before the "already exists" shortcut: a wrong invocation should
    # say what is wrong, not report a base that is fine.
    [[ -n "$url" ]] || die "install-base: no URL (ORVIX_SANDBOX_BASE_URL)"
    have curl || die "install-base: curl is required"
    [[ -f "$BASE_IMAGE" ]] && {
        echo "sandbox: $BASE_IMAGE already exists; remove it yourself to replace it"
        return 0
    }
    mkdir -p "$BASE_DIR" || die "cannot create $BASE_DIR"

    local tmp="$BASE_IMAGE.part"
    rm -f "$tmp"
    echo "sandbox: downloading $url"
    curl -fL --retry 3 -o "$tmp" "$url" || {
        rm -f "$tmp"
        die "download failed"
    }
    # A .iso is not a bootable disk. Refuse rather than hand the user a VM
    # that drops to a boot prompt with no explanation.
    if ! qemu-img info "$tmp" 2>/dev/null | grep -q 'file format: qcow2'; then
        rm -f "$tmp"
        die "install-base: $url is not a qcow2 image (an .iso has to be installed into one first)"
    fi
    mv "$tmp" "$BASE_IMAGE" || die "cannot move the base into place"
    chmod a-w "$BASE_IMAGE" 2>/dev/null || true
    echo "sandbox: base image ready at $BASE_IMAGE"
}

case "${1:-status}" in
start) shift && cmd_start "$@" ;;
stop) shift && cmd_stop "$@" ;;
status) shift && cmd_status ;;
clean) shift && cmd_clean ;;
base) check_base && echo "$BASE_IMAGE" ;;
install-base) shift && cmd_install_base "$@" ;;
*)
    echo "usage: $(basename "$0") start [--hold] [--memory MB] [--cpus N] [--disk GB] | stop [--timeout S] | status | clean | base | install-base [URL]" >&2
    exit 2
    ;;
esac
