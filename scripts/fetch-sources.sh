#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TP="$ROOT/third_party"
mkdir -p "$TP"

fetch() {
  local name="$1" url="$2" ref="$3" commit="$4" submodules="${5:-}"
  local dir="$TP/$name"
  if [ -d "$dir/.git" ] && [ "$(git -C "$dir" rev-parse HEAD 2>/dev/null)" = "$commit" ]; then
    echo "$name at $commit (present)"
    return
  fi
  if [ ! -d "$dir/.git" ]; then
    rm -rf "$dir"
    git init -q "$dir"
    git -C "$dir" remote add origin "$url"
  fi
  if ! git -C "$dir" fetch -q --depth 1 origin "$commit" 2>/dev/null; then
    git -C "$dir" fetch -q --depth 100 origin "$ref"
  fi
  git -C "$dir" -c advice.detachedHead=false checkout -q --force "$commit"
  [ "$(git -C "$dir" rev-parse HEAD)" = "$commit" ] || { echo "pin mismatch for $name"; exit 1; }
  if [ -n "$submodules" ]; then
    git -C "$dir" submodule update -q --init --depth 1 --recursive
  fi
  echo "$name at $commit"
}

fetch brlaser https://github.com/Owl-Maintain/brlaser.git v6.2.8 9bfea996dcffb694b608d4f00224344af9091083
fetch sane-backends https://gitlab.com/sane-project/backends.git brother_mfp_backend 641b75630dad5446e04c3927272b8b47e873d245
fetch libusb-cmake https://github.com/libusb/libusb-cmake.git v1.0.30-0 c8477c10ac2ac6b1718d4d498e102b9f18b776f5 submodules
fetch libjpeg-turbo https://github.com/libjpeg-turbo/libjpeg-turbo.git 3.2.1 7b4993786d856cbccabfc0ed2f923ba000e326cc

for PATCH in "$ROOT"/patches/sane-backends-*.patch; do
  if git -C "$TP/sane-backends" apply --check "$PATCH" 2>/dev/null; then
    git -C "$TP/sane-backends" apply "$PATCH"
    echo "applied $(basename "$PATCH")"
  elif git -C "$TP/sane-backends" apply --reverse --check "$PATCH" 2>/dev/null; then
    echo "$(basename "$PATCH") already applied"
  else
    echo "cannot apply $(basename "$PATCH")"
    exit 1
  fi
done
