#!/usr/bin/env bats
# orvix shell: the login shell. fish by default, and the /etc/shells line that
# chsh needs — Arch's fish package does not add one, so without it the change
# is refused.

load helpers

setup() {
    orvix_setup
    BIN="$BATS_TEST_TMPDIR/bin"
    mkdir -p "$BIN" "$BATS_TEST_TMPDIR/etc"
    export ORVIX_ETC_SHELLS="$BATS_TEST_TMPDIR/etc/shells"
    printf '/bin/sh\n/bin/bash\n' >"$ORVIX_ETC_SHELLS"
    LOGIN="$BATS_TEST_TMPDIR/login"
    : >"$LOGIN"
    # sudo records what it was asked to do instead of doing it
    cat >"$BIN/sudo" <<'EOF'
#!/bin/bash
if [[ "$1" == "tee" ]]; then cat >>"${@: -1}"; exit 0; fi
if [[ "$1" == "chsh" ]]; then printf '%s' "$3" >"$TEST_LOGIN"; exit 0; fi
echo "sudo $*"
EOF
    # getent reports the shell the last chsh set. The file starts empty, so
    # the fallback tests for an empty read, not a missing one.
    cat >"$BIN/getent" <<'EOF'
#!/bin/bash
shell=$(cat "$TEST_LOGIN" 2>/dev/null)
printf 'rice:x:1001:1001::/home/rice:%s\n' "${shell:-/bin/bash}"
EOF
    chmod +x "$BIN"/*
    # In front of the shared stubs: helpers.bash puts its own first, and the
    # getent here is what makes the account's shell predictable
    export TEST_LOGIN="$LOGIN" PATH="$BIN:$PATH"
    SCRIPT="$REPO/.data/orvix-cli/commands/shell.sh"
}

# emulates a machine with fish (or without, via ORVIX_SHELL_BIN)
shells() { bash -c "source '$SCRIPT' $*" 2>&1; }

@test "status: the login shell and what is installed, as JSON" {
    run shells status
    assert_success
    # The stub getent answers, so the account's shell is /bin/bash whatever
    # this machine uses
    echo "$output" | jq -e '.login == "/bin/bash"'
    # fish is installed on the machine running the tests; the point is that
    # the list reflects PATH, not a guess
    command -v fish >/dev/null && echo "$output" | jq -e '.installed | index("fish")'
}

@test "fish: the /etc/shells line is added when chsh would refuse" {
    run shells fish
    assert_success
    assert_output --partial "Adding"
    grep -qx '/usr/bin/fish' "$ORVIX_ETC_SHELLS"
    assert_equal "$(cat "$LOGIN")" "/usr/bin/fish"
    # The file's other lines are kept
    grep -qx '/bin/bash' "$ORVIX_ETC_SHELLS"
}

@test "fish: a shell already in /etc/shells is not added twice" {
    echo '/usr/bin/fish' >>"$ORVIX_ETC_SHELLS"
    run shells fish
    assert_success
    refute_output --partial "Adding"
    assert_equal "$(grep -c '^/usr/bin/fish$' "$ORVIX_ETC_SHELLS")" "1"
}

@test "fish: running it a second time does nothing" {
    shells fish >/dev/null
    run shells fish
    assert_success
    assert_output --partial "already the login shell"
}

@test "zsh: the same, on the other shell" {
    echo '/usr/bin/zsh' >>"$ORVIX_ETC_SHELLS"
    run shells zsh
    assert_success
    assert_equal "$(cat "$LOGIN")" "/usr/bin/zsh"
}

@test "a shell that is not fish or zsh is a usage error" {
    run shells bash
    assert_failure 2
    assert_output --partial "takes fish, zsh or install"
}

@test "an unknown subcommand is a usage error, not silence" {
    run shells nonsense
    assert_failure 2
    assert_output --partial "usage:"
}
