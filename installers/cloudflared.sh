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

case $(uname -m) in
    x86_64 | amd64) asset=cloudflared-linux-amd64 ;;
    aarch64 | arm64) asset=cloudflared-linux-arm64 ;;
    *) echo "cloudflared: no release for $(uname -m)" >&2; exit 1 ;;
esac

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
curl -fsSL "https://github.com/cloudflare/cloudflared/releases/download/$CLOUDFLARED_VERSION/$asset" -o "$tmp/$asset"
# The notes list "<asset>: <sha256>" for each file. The API returns them as
# one JSON string, so match the pair rather than a line.
curl -fsSL "https://api.github.com/repos/cloudflare/cloudflared/releases/tags/$CLOUDFLARED_VERSION" -o "$tmp/release.json"

want=$(grep -o "$asset: [0-9a-f]\{64\}" "$tmp/release.json" | head -n 1 | awk '{ print $2 }')
have=$(sha256sum "$tmp/$asset" | awk '{ print $1 }')
if [ -z "$want" ] || [ "$want" != "$have" ]; then
    echo "cloudflared: checksum of $asset does not match the release notes" >&2
    exit 1
fi

mkdir -p "$dest"
# Move into place so a running cloudflared is replaced, not overwritten.
install -m 755 "$tmp/$asset" "$dest/.cloudflared.new"
mv -f "$dest/.cloudflared.new" "$dest/cloudflared"
echo "installed: cloudflared $CLOUDFLARED_VERSION in $dest"
