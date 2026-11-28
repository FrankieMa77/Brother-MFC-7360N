#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
[ "$#" -eq 1 ] || { echo "usage: make-source-archive.sh <version>"; exit 2; }
VERSION="$1"
[ -n "${SOURCE_DATE_EPOCH:-}" ] || { echo "SOURCE_DATE_EPOCH must be set to the commit time of the release"; exit 2; }
TP="${THIRD_PARTY_DIR:-$ROOT/third_party}"
DIST="${DIST_DIR:-$ROOT/dist}"
FETCH="$ROOT/scripts/fetch-sources.sh"
PATCH_DIR="$ROOT/patches"
NAME="MFC-Desk-$VERSION-source-with-third-party"
OUT="$DIST/$NAME.tar.xz"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

[ -f "$FETCH" ] || { echo "missing $FETCH"; exit 1; }
[ -d "$TP" ] || { echo "missing third-party directory: $TP"; exit 1; }
mkdir -p "$DIST"

STAGE="$WORK/$NAME"
mkdir -p "$STAGE"
git -C "$ROOT" archive HEAD | tar -x -C "$STAGE"
[ -f "$STAGE/LICENSE" ] || { echo "repository snapshot is incomplete"; exit 1; }

pins="$(awk '/^fetch [A-Za-z0-9._-]+ https?:\/\// {print $2, $3, $4, $5}' "$FETCH")"
[ -n "$pins" ] || { echo "no pins found in fetch-sources.sh"; exit 1; }

{
  echo "# name url tag-or-branch commit"
  printf '%s\n' "$pins"
} > "$STAGE/PINS.txt"

mkdir -p "$STAGE/third_party"
while read -r pname purl pref pcommit; do
  src="$TP/$pname"
  [ -d "$src/.git" ] || [ -f "$src/.git" ] || { echo "missing source tree: $src"; exit 1; }
  [ "$(git -C "$src" rev-parse HEAD)" = "$pcommit" ] || { echo "pin mismatch for $pname"; exit 1; }
  mkdir -p "$STAGE/third_party/$pname"
  tar -C "$src" --exclude=.git -cf - . | tar -C "$STAGE/third_party/$pname" -xf -
done <<< "$pins"

for patch in "$PATCH_DIR"/*.patch; do
  [ -f "$patch" ] || { echo "no patches found"; exit 1; }
  target="$(basename "$patch" | sed -E 's/^(.*)-brother_mfp.*/\1/')"
  if [ -d "$STAGE/third_party/$target" ]; then
    if (cd "$STAGE/third_party/$target" && git apply --reverse --check "$patch" 2> /dev/null); then
      (cd "$STAGE/third_party/$target" && git apply --reverse "$patch")
    fi
  fi
done

STAMP="$(TZ=UTC date -r "$SOURCE_DATE_EPOCH" +%Y%m%d%H%M.%S)"
find "$STAGE" -exec env TZ=UTC touch -h -t "$STAMP" {} +
(cd "$WORK" && find "$NAME" | LC_ALL=C sort > list.txt)
(cd "$WORK" && COPYFILE_DISABLE=1 tar --no-recursion --uid 0 --gid 0 --uname root --gname wheel --no-xattrs -cf "$NAME.tar" -T list.txt)
rm -f "$OUT"
xz -9e -T1 -c "$WORK/$NAME.tar" > "$OUT"
[ -s "$OUT" ] || { echo "empty archive"; exit 1; }
echo "built $OUT"
