#!/bin/sh
# Install the hcloud CLI $HCLOUD_VERSION from its GitHub release into
# ~/.local/bin, after checking the archive against the release's checksums.
# Needs no root. Checks for itself, so rerunning changes nothing.
set -eu
: "${HCLOUD_VERSION:?set HCLOUD_VERSION in packages.txt}"
dest=${HCLOUD_DEST:-$HOME/.local/bin}

if [ -x "$dest/hcloud" ] && "$dest/hcloud" version 2>/dev/null | grep -q "^hcloud $HCLOUD_VERSION\$"; then
    echo "present: hcloud $HCLOUD_VERSION"
    exit 0
fi

case $(uname -s) in
    Linux) os=linux ;;
    Darwin) os=darwin ;;
    *) echo "hcloud: no release for $(uname -s)" >&2; exit 1 ;;
esac
case $(uname -m) in
    x86_64 | amd64) arch=amd64 ;;
    aarch64 | arm64) arch=arm64 ;;
    *) echo "hcloud: no release for $(uname -m)" >&2; exit 1 ;;
esac
asset=hcloud-$os-$arch.tar.gz
base=https://github.com/hetznercloud/cli/releases/download/v$HCLOUD_VERSION

sha256() {
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum "$1" | awk '{ print $1 }'
    else
        shasum -a 256 "$1" | awk '{ print $1 }'
    fi
}

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
curl -fsSL "$base/$asset" -o "$tmp/$asset"
curl -fsSL "$base/checksums.txt" -o "$tmp/checksums.txt"

want=$(awk -v f="$asset" '$2 == f { print $1 }' "$tmp/checksums.txt")
have=$(sha256 "$tmp/$asset")
if [ -z "$want" ] || [ "$want" != "$have" ]; then
    echo "hcloud: checksum of $asset does not match checksums.txt" >&2
    exit 1
fi

tar -xzf "$tmp/$asset" -C "$tmp" hcloud
mkdir -p "$dest"
# Move into place so a running hcloud is replaced, not overwritten.
install -m 755 "$tmp/hcloud" "$dest/.hcloud.new"
mv -f "$dest/.hcloud.new" "$dest/hcloud"
echo "installed: hcloud $HCLOUD_VERSION in $dest"
