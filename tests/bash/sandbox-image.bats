#!/usr/bin/env bats
# sandbox-image.sh: fetching the ~12 GB system image. These tests never touch
# the network: they serve files from a local directory with file:// URLs.

# shellcheck disable=SC2030,SC2031 # @bats runs each test in its own subshell
load helpers

setup() {
    orvix_setup
    export HOME="$BATS_TEST_TMPDIR/home" XDG_DATA_HOME="$BATS_TEST_TMPDIR/data"
    mkdir -p "$HOME"
    DEST_DIR="$XDG_DATA_HOME/orvix/sandbox"
    DEST="$DEST_DIR/orvix-sandbox-sys.qcow2"
    PART="$DEST.part"
    SCRIPT="$REPO/plugins/orvix-sandbox/bin/sandbox-image.sh"
    # A "remote" copy of a real qcow2
    SRC="$BATS_TEST_TMPDIR/remote/orvix-sandbox-sys.qcow2"
    mkdir -p "$(dirname "$SRC")"
    qemu-img create -q -f qcow2 "$SRC" 32M
    export ORVIX_SANDBOX_IMAGE_URL="file://$SRC"
    unset ORVIX_SANDBOX_IMAGE_SHA
}

teardown() { repo_unchanged; }

img() { bash "$SCRIPT" "$@"; }

@test "status: nothing installed is reported as such" {
    run img status
    assert_success
    echo "$output" | jq -e '.present == false'
    echo "$output" | jq -e --arg d "$DEST" '.path == $d'
}

@test "fetch: a qcow2 lands at the expected name, read-only" {
    run img fetch
    assert_success
    assert [ -f "$DEST" ]
    refute [ -e "$PART" ]
    # The sandbox only reads it
    refute [ -w "$DEST" ]
    # And it is a real qcow2, not an error page
    qemu-img info --output=json "$DEST" | tr -d '\n' | grep -q '"format": *"qcow2"'
}

@test "fetch: a second run does not download again" {
    img fetch >/dev/null
    local before after
    before=$(stat -c %Y "$DEST")
    sleep 1
    run img fetch
    assert_success
    assert_output --partial "already here"
    after=$(stat -c %Y "$DEST")
    assert_equal "$before" "$after"
}

@test "fetch: a 404 (an HTML page) is refused and removed" {
    printf '<html>not found</html>' >"$BATS_TEST_TMPDIR/remote/bad.qcow2"
    export ORVIX_SANDBOX_IMAGE_URL="file://$BATS_TEST_TMPDIR/remote/bad.qcow2"
    run img fetch
    assert_failure
    assert_output --partial "not a qcow2"
    refute [ -e "$DEST" ]
    refute [ -e "$PART" ]
}

@test "fetch: a SHA-256 mismatch deletes the download rather than trusting it" {
    ORVIX_SANDBOX_IMAGE_SHA="0000000000000000000000000000000000000000000000000000000000000000"
    export ORVIX_SANDBOX_IMAGE_SHA
    run img fetch
    assert_failure
    assert_output --partial "does not match"
    refute [ -e "$DEST" ]
    refute [ -e "$PART" ]
}

@test "fetch: a matching SHA-256 is accepted" {
    ORVIX_SANDBOX_IMAGE_SHA="$(sha256sum "$SRC" | cut -d' ' -f1)"
    export ORVIX_SANDBOX_IMAGE_SHA
    run img fetch
    assert_success
    assert_output --partial "matches"
    assert [ -f "$DEST" ]
}

@test "fetch: a partial download is resumed, not restarted" {
    # Leave a .part half-written, as a dropped connection would
    mkdir -p "$DEST_DIR"
    head -c 65536 "$SRC" >"$PART"
    run img fetch
    assert_success
    assert [ -f "$DEST" ]
    refute [ -e "$PART" ]
    # Resumed, so the whole file is there
    qemu-img info --output=json "$DEST" | tr -d '\n' | grep -q '"format": *"qcow2"'
}

@test "fetch: an unusable file at the destination is replaced" {
    mkdir -p "$DEST_DIR"
    printf 'junk' >"$DEST"
    chmod u+w "$DEST"
    run img fetch
    assert_success
    qemu-img info --output=json "$DEST" | tr -d '\n' | grep -q '"format": *"qcow2"'
}

@test "remove: deletes the image and any partial download" {
    img fetch >/dev/null
    touch "$PART"
    run img remove
    assert_success
    refute [ -e "$DEST" ]
    refute [ -e "$PART" ]
}

@test "status: reports a partial download so the page can say it resumes" {
    mkdir -p "$DEST_DIR"
    head -c 1024 "$SRC" >"$PART"
    run img status
    assert_success
    echo "$output" | jq -e '.partial == true'
    echo "$output" | jq -e '.partial_bytes == 1024'
}

@test "an unknown subcommand is a usage error" {
    run img nonsense
    assert_failure 2
    assert_output --partial "usage:"
}
