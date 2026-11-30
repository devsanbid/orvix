#!/usr/bin/env bats
# browser-fonts.sh: the page font of the Chromium and Firefox families. Two
# engines, two mechanisms — webkit.webprefs in a Chromium profile's
# Preferences, a marked block in a Firefox profile's user.js.

load helpers

setup() {
    orvix_setup
    export HOME="$BATS_TEST_TMPDIR/home" XDG_CONFIG_HOME="$BATS_TEST_TMPDIR/home/.config"
    CONF="$HOME/.config"
    SCRIPT="$REPO/quickshell/.config/quickshell/scripts/browser-fonts.sh"
    # One Chromium profile and one Firefox profile, both with the file each
    # engine keeps its settings in
    mkdir -p "$CONF/chromium/Default"
    echo '{"webkit":{"webprefs":{"default_font_size":16}}}' >"$CONF/chromium/Default/Preferences"
    mkdir -p "$CONF/zen/abc.Default (release)"
    : >"$CONF/zen/abc.Default (release)/prefs.js"
}

teardown() { repo_unchanged; }

fonts() { bash "$SCRIPT" "$@"; }

@test "list: both engines, with what each profile has now" {
    run fonts list
    assert_success
    echo "$output" | jq -e '.[] | select(.engine == "chromium" and .size == 16)'
    echo "$output" | jq -e '.[] | select(.engine == "firefox" and .browser == "zen")'
}

@test "chromium: the size and family land in webkit.webprefs" {
    run fonts set chromium '{"size":20,"family":"CaskaydiaCove NF"}'
    assert_success
    assert_output --partial "chromium: 1 profile(s) updated"
    local prefs="$CONF/chromium/Default/Preferences"
    assert_equal "$(jq -r '.webkit.webprefs.default_font_size' "$prefs")" "20"
    # The family name goes in fonts.<slot>.[script]; default_font_family is an
    # enum (2 = sans-serif) and must stay one
    assert_equal "$(jq -r '.webkit.webprefs.fonts.standard.Zyyy' "$prefs")" "CaskaydiaCove NF"
    assert_equal "$(jq -r '.webkit.webprefs.default_font_family' "$prefs")" "null"
    # The minimum follows the size, and the rest of the file is kept
    assert_equal "$(jq -r '.webkit.webprefs.minimum_font_size' "$prefs")" "12"
    assert_equal "$(jq -r '.webkit.webprefs.default_font_size' "$prefs")" "20"
    # A size and a family do not touch the browser's flags
    [ ! -f "$CONF/chromium-flags.conf" ]
}

@test "interface scale is a marked flags block, and a later size-only set leaves it" {
    printf '%s\n' '--ozone-platform=wayland' >"$CONF/chromium-flags.conf"
    run fonts set chromium '{"size":20,"family":"CaskaydiaCove NF","ui":1.5}'
    assert_success
    local flags="$CONF/chromium-flags.conf"
    grep -qxF '# >>> orvix browser font' "$flags"
    grep -qxF -- '--force-device-scale-factor=1.5' "$flags"
    grep -qxF -- '--ozone-platform=wayland' "$flags"
    assert_equal "$(jq -r '.webkit.webprefs.default_font_size' "$CONF/chromium/Default/Preferences")" "20"
    # The next set names no scale, so the flags stay
    fonts set chromium '{"size":22,"family":"CaskaydiaCove NF"}' >/dev/null
    grep -qxF -- '--force-device-scale-factor=1.5' "$flags"
    assert_equal "$(jq -r '.webkit.webprefs.default_font_size' "$CONF/chromium/Default/Preferences")" "22"

    run fonts set firefox '{"size":18,"ui":1.5}'
    assert_success
    local js="$CONF/zen/abc.Default (release)/user.js"
    grep -q 'layout.css.devPixelsPerPx", "1.5"' "$js"
    grep -q 'font.size.variable.x-western", 18' "$js"
}

@test "chromium: a profile's other Preferences are untouched" {
    echo '{"webkit":{"webprefs":{"default_font_size":16}},"session":{"x":1},"profile":{"name":"Keep me"}}' \
        >"$CONF/chromium/Default/Preferences"
    fonts set chromium '{"size":22}' >/dev/null
    assert_equal "$(jq -r '.profile.name' "$CONF/chromium/Default/Preferences")" "Keep me"
    assert_equal "$(jq -r '.session.x' "$CONF/chromium/Default/Preferences")" "1"
}

@test "firefox: a marked block in user.js, which wins over prefs.js" {
    run fonts set firefox '{"size":18,"family":"CaskaydiaCove NF"}'
    assert_success
    local js="$CONF/zen/abc.Default (release)/user.js"
    assert [ -f "$js" ]
    grep -qx '# >>> orvix browser font' "$js"
    grep -q 'font.size.variable.x-western", 18' "$js"
    grep -q 'font.name.sans-serif.x-western", "CaskaydiaCove NF"' "$js"
    grep -qx '# <<< orvix browser font' "$js"
}

@test "firefox: setting twice replaces the block, keeping the user's own lines" {
    local js="$CONF/zen/abc.Default (release)/user.js"
    printf '%s\n' 'user_pref("my.own.pref", true);' >"$js"
    fonts set firefox '{"size":18}' >/dev/null
    fonts set firefox '{"size":15}' >/dev/null
    # One marked block, and the user's line still there
    assert_equal "$(grep -c '>>> orvix browser font' "$js")" "1"
    grep -qx 'user_pref("my.own.pref", true);' "$js"
    grep -q 'font.size.variable.x-western", 15' "$js"
    refute grep -q 'x-western", 18' "$js"
}

@test "set: a size outside 6..48 is refused, and nothing is written" {
    run fonts set chromium '{"size":99}'
    assert_failure 2
    assert_output --partial "6..48"
    assert_equal "$(jq -r '.webkit.webprefs.default_font_size' "$CONF/chromium/Default/Preferences")" "16"
}

@test "set: an engine that isn't one of the two is a usage error" {
    run fonts set opera '{"size":16}'
    assert_failure 2
    assert_output --partial "not chromium or firefox"
}

@test "set: no browser of that engine is an error, not a silent success" {
    rm -rf "$CONF/chromium"
    run fonts set chromium '{"size":16}'
    assert_failure
    assert_output --partial "no chromium browser found"
}

@test "list: an empty machine is an empty array" {
    rm -rf "$CONF/chromium" "$CONF/zen"
    run fonts list
    assert_success
    assert_output "[]"
}
