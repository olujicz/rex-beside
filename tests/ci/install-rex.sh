#!/bin/sh
# Installs the rex command for CI, without its services: reads the release
# manifest of a channel, checks the archive's SHA-256 and puts rex in DEST.
# On GitHub Actions it also adds DEST to the PATH of later steps. Needs
# curl, jq and unzip.
#
# Usage: tests/ci/install-rex.sh DEST
#   REX_CHANNEL: stable (the default) or another release channel
set -eu
dest=${1:?usage: install-rex.sh DEST}
channel=${REX_CHANNEL:-stable}
os=$(uname -s | tr '[:upper:]' '[:lower:]')
arch=$(uname -m | sed -e 's/x86_64/amd64/' -e 's/aarch64/arm64/')
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
curl -fsSL --retry 3 -o "$work/manifest.json" "https://blob.superlogical.com/api/releases/rex/$channel"
artifact=$(jq -c --arg os "$os" --arg arch "$arch" '
    [.artifacts[] | select(.os == $os and .arch == $arch and .filename == "rex-\($os)-\($arch).zip")][0] // empty' \
    "$work/manifest.json")
if [ -z "$artifact" ]; then
    echo "install-rex: the $channel channel has no .zip for $os/$arch" >&2
    exit 1
fi
curl -fsSL --retry 3 -o "$work/rex.zip" "$(printf '%s' "$artifact" | jq -r .downloadUrl)"
want=$(printf '%s' "$artifact" | jq -r .sha256)
got=$( (sha256sum "$work/rex.zip" 2>/dev/null || shasum -a 256 "$work/rex.zip") | cut -d ' ' -f 1)
if [ "$got" != "$want" ]; then
    echo "install-rex: checksum mismatch: expected $want, got $got" >&2
    exit 1
fi
unzip -q "$work/rex.zip" -d "$work/x"
bin=$(find "$work/x" -type f -name rex | head -n 1)
[ -n "$bin" ] || {
    echo "install-rex: no rex in the archive" >&2; exit 1
}
mkdir -p "$dest" && cp "$bin" "$dest/rex" && chmod 755 "$dest/rex"
[ -z "${GITHUB_PATH:-}" ] || printf '%s\n' "$dest" >>"$GITHUB_PATH"
echo "installed rex $(jq -r .version "$work/manifest.json") ($channel) in $dest"
