#!/usr/bin/env bash
# sandbox-image.sh - Fetch and verify the sandbox system image
#
#   sandbox-image.sh status        is the image here, and is it usable?
#   sandbox-image.sh fetch         download it (resumable)
#   sandbox-image.sh remove        delete it again
#
# The image is ~12 GB, so this is built to survive a bad connection: the
# download resumes, a .part file is kept on failure, and the SHA-256 is
# checked before the file is given its final name. An image that fails the
# check is deleted, never left half-trusted.
#
# Where it comes from:
#   ORVIX_SANDBOX_IMAGE_URL   the URL (a plain HTTP file, or a GitHub release)
#   ORVIX_SANDBOX_IMAGE_SHA   the expected SHA-256 (empty skips the check)
#
# Both also live in the plugin's settings, so the user does not need the
# environment.

set -u

DEST_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/orvix/sandbox"
DEST="$DEST_DIR/orvix-sandbox-sys.qcow2"
PART="$DEST.part"
META="${XDG_CONFIG_HOME:-$HOME/.config}/quickshell/plugins/sandbox/image.json"

# The published image. Kept in one place so the plugin, the CLI and the docs
# cannot disagree about where the file is.
DEFAULT_URL="https://github.com/devsanbid/orvix-sandbox-sys/releases/latest/download/orvix-sandbox-sys.qcow2"
DEFAULT_SHA=""

die() {
    echo "sandbox-image: $*" >&2
    exit 1
}

have() { command -v "$1" >/dev/null 2>&1; }

# url and sha from the environment, then the plugin's own settings file,
# then the built-in defaults. The settings win over the defaults so a fork
# can point at its own release without editing this script.
setting() {
    local key=$1
    [[ -f "$META" ]] || return 0
    have jq || return 0
    jq -r --arg k "$key" '.[$k] // empty' "$META" 2>/dev/null
}

image_url() {
    local v=${ORVIX_SANDBOX_IMAGE_URL:-}
    [[ -n "$v" ]] || v=$(setting url)
    [[ -n "$v" ]] || v=$DEFAULT_URL
    printf '%s\n' "$v"
}

image_sha() {
    local v=${ORVIX_SANDBOX_IMAGE_SHA:-}
    [[ -n "$v" ]] || v=$(setting sha)
    [[ -n "$v" ]] || v=$DEFAULT_SHA
    printf '%s\n' "$v"
}

json_str() {
    local s=$1
    s=${s//\\/\\\\}
    s=${s//\"/\\\"}
    printf '"%s"' "$s"
}

# A usable image: a qcow2, not a 404 page downloaded to disk.
image_ok() {
    [[ -f "$1" ]] || return 1
    [[ -s "$1" ]] || return 1
    have qemu-img || return 1
    qemu-img info --output=json "$1" 2>/dev/null | tr -d '\n' |
        grep -q '"format": *"qcow2"'
}

cmd_status() {
    local present=false bytes=0 part=false part_bytes=0
    if [[ -f "$DEST" ]]; then
        present=true
        bytes=$(stat -c %s "$DEST" 2>/dev/null || echo 0)
    fi
    if [[ -f "$PART" ]]; then
        part=true
        part_bytes=$(stat -c %s "$PART" 2>/dev/null || echo 0)
    fi
    printf '{"present": %s, "bytes": %s, "path": %s, "partial": %s, "partial_bytes": %s, "url": %s}\n' \
        "$present" "$bytes" "$(json_str "$DEST")" "$part" "$part_bytes" "$(json_str "$(image_url)")"
}

cmd_fetch() {
    have curl || die "curl is required"
    have qemu-img || die "qemu-img is required (pacman -S qemu-desktop)"
    mkdir -p "$DEST_DIR" || die "cannot create $DEST_DIR"

    if [[ -f "$DEST" ]] && image_ok "$DEST"; then
        echo "sandbox-image: already here ($DEST)"
        return 0
    fi
    # A file that is not a qcow2 is not a partial download: it is wrong, and
    # resuming on top of it would produce a bigger wrong file.
    if [[ -f "$DEST" ]]; then
        echo "sandbox-image: $DEST is not a usable image; removing it" >&2
        rm -f "$DEST" || die "cannot remove $DEST"
    fi

    local url sha
    url=$(image_url)
    sha=$(image_sha)
    [[ -n "$url" ]] || die "no image URL (set ORVIX_SANDBOX_IMAGE_URL)"

    echo "sandbox-image: downloading the system image (about 12 GB)"
    echo "sandbox-image: from $url"
    # -C - resumes what a dropped connection left; a fresh download is the
    # same command when .part does not exist yet
    if ! curl -fL --retry 5 --retry-delay 5 -C - -o "$PART" "$url"; then
        die "download failed; $PART is kept, run 'sandbox-image fetch' to resume"
    fi

    if ! image_ok "$PART"; then
        rm -f "$PART"
        die "what was downloaded is not a qcow2 image (a 404 page, or the wrong file); nothing was installed"
    fi

    if [[ -n "$sha" ]]; then
        echo "sandbox-image: checking the SHA-256"
        local got
        got=$(sha256sum "$PART" | cut -d' ' -f1)
        if [[ "$got" != "$sha" ]]; then
            rm -f "$PART"
            die "the download does not match the expected SHA-256 (got $got); it was deleted rather than trusted"
        fi
        echo "sandbox-image: SHA-256 matches"
    else
        echo "sandbox-image: no SHA-256 configured, skipping the check"
    fi

    mv "$PART" "$DEST" || die "cannot move the image into place"
    # Read-only like the old base: the sandbox only ever reads it.
    chmod a-w "$DEST" 2>/dev/null || true
    echo "sandbox-image: ready at $DEST"
}

cmd_remove() {
    local removed=0
    for f in "$DEST" "$PART"; do
        [[ -e "$f" ]] || continue
        chmod u+w "$f" 2>/dev/null || true
        rm -f "$f" && removed=$((removed + 1))
    done
    if ((removed)); then
        echo "sandbox-image: removed ($removed file(s))"
    else
        echo "sandbox-image: nothing to remove"
    fi
}

case "${1:-status}" in
status) cmd_status ;;
fetch) cmd_fetch ;;
remove) cmd_remove ;;
*)
    echo "usage: $(basename "$0") status|fetch|remove" >&2
    exit 2
    ;;
esac
