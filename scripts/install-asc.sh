#!/bin/bash
# Installs the pinned App Store Connect CLI (asc, https://asccli.sh) from its
# GitHub release and checks the binary's SHA-256 before putting it on disk.
#
#   scripts/install-asc.sh            # into ~/.local/bin
#   scripts/install-asc.sh DIR        # into DIR (CI: $RUNNER_TEMP/bin)
#
# Homebrew is not used: the GitHub runner image's formula snapshot lagged by
# several releases (7.3.0 when 7.8.0 was out). To upgrade, change ASC_VERSION
# and both hashes from asc_<version>_checksums.txt on the release page.
# scripts/release-ios.sh refuses any other asc version.

set -euo pipefail

ASC_VERSION=7.8.0
case "$(uname -m)" in
  arm64)  arch=arm64; sha256=45a21745c5cc2f180e9a73b0fafffb22ca4d83d0f67c54275eecc9703daa659a ;;
  x86_64) arch=amd64; sha256=ecb251442c738c32eee5167ac6ed1f53edacdd039da1d601d527c40b957b31ed ;;
  *) echo "error: no asc build for $(uname -m)" >&2; exit 1 ;;
esac
[[ "$(uname -s)" == Darwin ]] || { echo "error: this installs the macOS build of asc" >&2; exit 1; }

dir="${1:-$HOME/.local/bin}"
if [[ -x "$dir/asc" ]] && echo "$sha256  $dir/asc" | shasum -a 256 -c - >/dev/null 2>&1; then
  echo "✓ asc $ASC_VERSION is already in $dir"
  exit 0
fi

tmp=$(mktemp)
trap 'rm -f "$tmp"' EXIT
curl -fsSL --retry 3 -o "$tmp" \
  "https://github.com/rorkai/App-Store-Connect-CLI/releases/download/$ASC_VERSION/asc_${ASC_VERSION}_macOS_$arch"
echo "$sha256  $tmp" | shasum -a 256 -c - >/dev/null \
  || { echo "error: asc $ASC_VERSION download does not match its pinned SHA-256" >&2; exit 1; }
mkdir -p "$dir"
install -m 755 "$tmp" "$dir/asc"
echo "✓ Installed asc $ASC_VERSION to $dir/asc"
