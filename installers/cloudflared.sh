#!/bin/sh
# Install cloudflared $CLOUDFLARED_VERSION from its GitHub release into
# ~/.local/bin, after checking the binary against the SHA256 list in the
# release notes. Needs no root. Checks for itself, so rerunning changes nothing.
set -eu
: "${CLOUDFLARED_VERSION:?set CLOUDFLARED_VERSION in packages.txt}"
dest=${CLOUDFLARED_DEST:-$HOME/.local/bin}

if [ -x "$dest/cloudflared" ] && "$dest/cloudflared" --version 2>/dev/null | grep -q "version $CLOUDFLARED_VERSION "; then
    echo "present: cloudflared $CLOUDFLARED_VERSION"
    exit 0
fi

case $(uname -s) in
    Linux) os=linux ;;
    Darwin) os=darwin ;;
    *) echo "cloudflared: no release for $(uname -s)" >&2; exit 1 ;;
esac
case $(uname -m) in
    x86_64 | amd64) arch=amd64 ;;
    aarch64 | arm64) arch=arm64 ;;
    *) echo "cloudflared: no release for $(uname -m)" >&2; exit 1 ;;
esac
case $os in
    linux) asset=cloudflared-linux-$arch ;;
    darwin) asset=cloudflared-darwin-$arch.tgz ;;
esac

sha256() {
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum "$1" | awk '{ print $1 }'
    else
        shasum -a 256 "$1" | awk '{ print $1 }'
    fi
}

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
curl -fsSL "https://github.com/cloudflare/cloudflared/releases/download/$CLOUDFLARED_VERSION/$asset" -o "$tmp/$asset"
# The notes list "<asset>: <sha256>" for each file. The API returns them as
# one JSON string, so match the pair rather than a line.
curl -fsSL "https://api.github.com/repos/cloudflare/cloudflared/releases/tags/$CLOUDFLARED_VERSION" -o "$tmp/release.json"

case $asset in
    *.tgz)
        tar -xzf "$tmp/$asset" -C "$tmp" cloudflared
        bin="$tmp/cloudflared"
        ;;
    *) bin="$tmp/$asset" ;;
esac

asset_re=$(printf '%s' "$asset" | sed 's/\./\\./g')
want=$(grep -o "$asset_re: [0-9a-f]\{64\}" "$tmp/release.json" | head -n 1 | awk '{ print $2 }')
# On macOS, cloudflared's release notes publish the SHA256 of the extracted
# binary rather than the .tgz wrapper; accept either in case upstream changes.
have_bin=$(sha256 "$bin")
if [ "$bin" = "$tmp/$asset" ]; then
    have_asset=$have_bin
else
    have_asset=$(sha256 "$tmp/$asset")
fi
if [ -z "$want" ] || { [ "$want" != "$have_bin" ] && [ "$want" != "$have_asset" ]; }; then
    echo "cloudflared: checksum of $asset does not match the release notes" >&2
    exit 1
fi

mkdir -p "$dest"
# Move into place so a running cloudflared is replaced, not overwritten.
install -m 755 "$bin" "$dest/.cloudflared.new"
mv -f "$dest/.cloudflared.new" "$dest/cloudflared"
echo "installed: cloudflared $CLOUDFLARED_VERSION in $dest"
