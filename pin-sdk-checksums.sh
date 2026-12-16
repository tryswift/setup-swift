#!/usr/bin/env bash
# Pins the sha256 of every Swift SDK bundle (static-linux, wasm, android) of one release in
# sdk-checksums.txt. A bundle is pinned only after its published .sig verifies against the pinned
# keys (verify-gpg.sh), so gpg is required. Kinds already pinned for the version are left as they are.
# Usage: pin-sdk-checksums.sh <swift-version>
set -euo pipefail

v="${1:?usage: pin-sdk-checksums.sh <swift-version>}"
[[ "$v" =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?$ ]] || { echo "::error::unexpected Swift version '$v'"; exit 1; }
command -v gpg > /dev/null || { echo "::error::gpg is required to pin SDK checksums"; exit 1; }
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=verify-gpg.sh
. "$here/verify-gpg.sh"
checksums="$here/sdk-checksums.txt"

sha256_of() {
  if command -v sha256sum > /dev/null; then sha256sum "$1" | cut -d' ' -f1; else shasum -a 256 "$1" | cut -d' ' -f1; fi
}

fetch() { # url dest
  curl --fail --silent --show-error --location --retry 5 --retry-delay 5 --retry-all-errors \
    --connect-timeout 30 --output "$2" "$1" || { echo "::error::Failed to download $1"; return 1; }
}

work="$(mktemp -d "${RUNNER_TEMP:-/tmp}/pin-sdk.XXXXXX")"
trap 'rm -r -f "$work"' EXIT

lines=()
for kind in static-linux wasm android; do
  if awk -v v="$v" -v k="$kind" '$1 == v && $2 == k {found = 1} END {exit !found}' "$checksums"; then
    echo "$v $kind already pinned"
    continue
  fi
  case "$kind" in
    static-linux) dir=static-sdk; file="swift-${v}-RELEASE_static-linux-0.1.0.artifactbundle.tar.gz" ;;
    wasm) dir=wasm-sdk; file="swift-${v}-RELEASE_wasm.artifactbundle.tar.gz" ;;
    android) dir=android-sdk; file="swift-${v}-RELEASE_android.artifactbundle.tar.gz" ;;
  esac
  url="https://download.swift.org/swift-${v}-release/${dir}/swift-${v}-RELEASE/${file}"
  echo "Downloading $url"
  fetch "$url" "$work/$file"
  fetch "$url.sig" "$work/$file.sig"
  verify_gpg_signature "$work/$file" "$work/$file.sig" "$work"
  lines+=("$(printf '%s %-12s %s' "$v" "$kind" "$(sha256_of "$work/$file")")")
  rm -f "$work/$file" "$work/$file.sig"
done

[ "${#lines[@]}" -gt 0 ] || exit 0
# Newest first: the new lines go right after the header comment.
printf '%s\n' "${lines[@]}" > "$work/new.txt"
awk -v new="$work/new.txt" '
  function emit(  line) { while ((getline line < new) > 0) print line; done = 1 }
  !done && !/^#/ { emit() }
  { print }
  END { if (!done) emit() }' "$checksums" > "$work/sdk-checksums.txt"
cat "$work/sdk-checksums.txt" > "$checksums"
printf 'Pinned:\n'; printf '  %s\n' "${lines[@]}"
