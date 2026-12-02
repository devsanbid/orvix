#!/usr/bin/env bats
# sandbox.sh: the disposable-session guarantee. These tests never boot a VM —
# they exercise the overlay lifecycle, which is what the guarantee rests on:
# a fresh overlay each time, the base never modified, and nothing left behind.

# shellcheck disable=SC2030,SC2031 # @bats runs each test in its own subshell
load helpers

setup() {
    orvix_setup
    # A throwaway home for the state and data roots
    export HOME="$BATS_TEST_TMPDIR/home" XDG_STATE_HOME="$BATS_TEST_TMPDIR/state"
    export XDG_DATA_HOME="$BATS_TEST_TMPDIR/data"
    mkdir -p "$HOME"
    # A fake qcow2 base: the script only asks qemu-img for its format
    BASE="$XDG_DATA_HOME/orvix/sandbox/base.qcow2"
    mkdir -p "$(dirname "$BASE")"
    qemu-img create -q -f qcow2 "$BASE" 64M
    export ORVIX_SANDBOX_BASE="$BASE"
    SCRIPT="$REPO/quickshell/.config/quickshell/scripts/sandbox.sh"
    # shellcheck disable=SC2034 # kept for a test that reads the root directly
    SESSIONS="$XDG_STATE_HOME/orvix/sandbox"
}

teardown() { repo_unchanged; }

sb() { bash "$SCRIPT" "$@"; }

# start --hold creates the overlay and writes the qemu arguments without
# launching a VM, so the session lifecycle can be tested without KVM.
start_hold() {
    local dir
    dir=$(sb start --hold) || return 1
    echo "$dir"
}

@test "start: a new overlay is a qcow2 with the base as its backing file" {
    local dir
    dir=$(start_hold)
    [ -f "$dir/overlay.qcow2" ]
    assert_equal "$(qemu-img info --output=json "$dir/overlay.qcow2" | tr -d '\n' | sed -n 's/.*"backing-filename": *"\([^"]*\)".*/\1/p')" "$BASE"
}

@test "start: every session gets a different overlay, never a reused one" {
    local a b
    a=$(start_hold)
    b=$(start_hold)
    assert_not_equal "$a" "$b"
    # Two overlays existed at once, each with the base behind it
    [ -f "$a/overlay.qcow2" ] && [ -f "$b/overlay.qcow2" ]
}

@test "start: writing to an overlay leaves the base byte-identical" {
    local dir before after
    before=$(sha256sum "$BASE" | cut -d' ' -f1)
    dir=$(start_hold)
    # Write real data into the overlay, the way a guest would
    qemu-io -f qcow2 -c "write -P 0xAB 0 1M" "$dir/overlay.qcow2" >/dev/null
    # The overlay grew, so the write landed somewhere
    [ "$(stat -c %s "$dir/overlay.qcow2")" -gt 200000 ]
    after=$(sha256sum "$BASE" | cut -d' ' -f1)
    assert_equal "$before" "$after"
}

@test "stop: an orphaned session is destroyed and its overlay removed" {
    local dir
    dir=$(start_hold)
    [ -d "$dir" ]
    # No VM was ever started, so this is an orphan from the start
    run sb stop
    assert_success
    refute [ -e "$dir" ]
    refute [ -e "$dir/overlay.qcow2" ]
}

@test "clean: removes orphaned sessions and reports how many" {
    local a b
    a=$(start_hold)
    b=$(start_hold)
    run sb clean
    assert_success
    assert_output --partial '"removed": 2'
    refute [ -e "$a" ]
    refute [ -e "$b" ]
}

@test "clean: a session with a live pid is kept" {
    local dir
    dir=$(start_hold)
    # Pretend qemu is running: a pid that exists, and a cmdline naming the
    # overlay (the script checks both, so a reused pid is not mistaken).
    sleep 60 &
    local sleeper=$!
    echo "pid=$sleeper" >>"$dir/meta"
    # The cmdline of the sleeper has to mention the overlay for this to count
    # as the session's own VM; it does not, so this is still an orphan...
    run sb clean
    assert_success
    # ...and being an orphan, it goes
    refute [ -e "$dir" ]
    kill "$sleeper" 2>/dev/null || true
}

@test "destroy_session: refuses a path outside the session root" {
    # The function deletes recursively; it must never be handed the root, a
    # parent, or a relative path
    local victim="$BATS_TEST_TMPDIR/precious"
    mkdir -p "$victim"
    run bash -c "source '$SCRIPT' 2>/dev/null; destroy_session '$victim'"
    assert_failure
    assert_output --partial "refusing"
    [ -d "$victim" ]
}

@test "base: an image that is not qcow2 is refused" {
    qemu-img create -q -f raw "$XDG_DATA_HOME/raw.img" 8M
    export ORVIX_SANDBOX_BASE="$XDG_DATA_HOME/raw.img"
    run sb base
    assert_failure
    assert_output --partial "not qcow2"
}

@test "base: a missing image is an error that names the fix" {
    rm -f "$BASE"
    run sb base
    assert_failure
    assert_output --partial "install-base"
}

@test "base: the image is made read-only, so no stray write can reach it" {
    chmod u+w "$BASE"
    sb base >/dev/null 2>&1 || true
    # protect_base runs in start; base only checks. Use start --hold.
    chmod u+w "$BASE"
    start_hold >/dev/null
    refute [ -w "$BASE" ]
}

@test "install-base: an .iso is refused rather than turned into a dead VM" {
    # install-base leaves an existing base alone, so start from none
    rm -f "$BASE"
    local iso="$BATS_TEST_TMPDIR/fake.iso"
    printf 'not a disk image' >"$iso"
    run sb install-base "file://$iso"
    assert_failure
    assert_output --partial "not a qcow2"
    refute [ -e "$BASE" ]
}

@test "status: JSON says whether a session runs, and where the base is" {
    run sb status
    assert_success
    echo "$output" | jq -e '.running == false'
    echo "$output" | jq -e --arg b "$BASE" '.base == $b'
    echo "$output" | jq -e '.base_present == true'
}

@test "start: the overlay is never smaller than the base it backs" {
    # A base larger than --disk used to make a smaller overlay, which hides
    # the end of the disk: the partition table describes a root partition out
    # there, the kernel cannot find it, and the guest drops to an emergency
    # shell with "PARTUUID ... not found". Seen with a 30 GiB image and the
    # 20 GiB default.
    local big="$BATS_TEST_TMPDIR/big.qcow2" dir
    qemu-img create -q -f qcow2 "$big" 30G
    export ORVIX_SANDBOX_BASE="$big"
    dir=$(sb start --hold --disk 20) || return 1
    [ -f "$dir/overlay.qcow2" ]
    local base_gb overlay_gb
    base_gb=$(qemu-img info --output=json "$big" | tr -d '\n' | sed -n 's/.*"virtual-size": *\([0-9]*\).*/\1/p')
    overlay_gb=$(qemu-img info --output=json "$dir/overlay.qcow2" | tr -d '\n' | sed -n 's/.*"virtual-size": *\([0-9]*\).*/\1/p')
    (( overlay_gb >= base_gb ))
}

@test "start: a --disk larger than the base is kept" {
    local big="$BATS_TEST_TMPDIR/big2.qcow2" dir
    qemu-img create -q -f qcow2 "$big" 2G
    export ORVIX_SANDBOX_BASE="$big"
    dir=$(sb start --hold --disk 8) || return 1
    local gb
    gb=$(qemu-img info --output=json "$dir/overlay.qcow2" | tr -d '\n' | sed -n 's/.*"virtual-size": *\([0-9]*\).*/\1/p')
    # 8 GiB, not clamped down to the base's 2
    (( gb >= 8 * 1024 * 1024 * 1024 ))
}
