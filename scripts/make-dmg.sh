#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="MFC Desk"
BUILD="$ROOT/build"
DIST="$ROOT/dist"
APP_SRC="$BUILD/app/$APP_NAME.app"
MANIFEST="${MFC_MANIFEST:-$BUILD/app/MANIFEST.txt}"
VERSION="$(plutil -extract CFBundleShortVersionString raw "$ROOT/app/AppResources/Info.plist" 2> /dev/null || true)"
MNT=""
PARTIAL=""

detach() {
  if [ -n "$MNT" ] && [ -d "$MNT" ]; then
    hdiutil detach "$MNT" -force > /dev/null 2>&1 || true
    rmdir "$MNT" 2> /dev/null || true
    MNT=""
  fi
}
cleanup() {
  local rc=$?
  detach
  if [ "$rc" -ne 0 ] && [ -n "$PARTIAL" ]; then
    rm -f "$PARTIAL"
    echo "dmg removed: a check failed"
  fi
  exit "$rc"
}
trap cleanup EXIT

manifest_of() {
  (cd "$1" && find . -type f -print0 | LC_ALL=C sort -z | xargs -0 shasum -a 256)
}

verify_app() {
  local app="$1" file kind
  codesign --verify --deep --strict "$app"
  [ -s "$MANIFEST" ] || { echo "missing manifest: $MANIFEST"; return 1; }
  [ "$(manifest_of "$app")" = "$(cat "$MANIFEST")" ] || { echo "file hashes differ from MANIFEST.txt in $app"; return 1; }
  local found=0
  while IFS= read -r -d '' file; do
    if file -b "$file" | grep -q "Mach-O"; then
      found=$((found + 1))
      kind=c
      if otool -L "$file" 2> /dev/null | grep -q "libswift"; then kind=swift; fi
      "$ROOT/scripts/verify-binary.sh" "$file" "$kind"
    fi
  done < <(find "$app" -type f -print0)
  [ "$found" -gt 0 ] || { echo "no executables found in $app"; return 1; }
  return 0
}

selftest_slice() {
  local helper="$1" arch="$2" out
  out="$(mktemp)"
  if ! arch "-$arch" "$helper" selftest > "$out"; then
    rm -f "$out"
    echo "helper selftest failed ($arch)"
    return 1
  fi
  if [ "$(tail -c 4 "$out" | od -An -tx1 | tr -d ' \n')" != "4620320a" ]; then
    rm -f "$out"
    echo "helper selftest produced an unexpected stream ($arch)"
    return 1
  fi
  rm -f "$out"
}

selftest_helper() {
  local helper="$1/Contents/Helpers/mfc7360n-scan" host
  host="$(uname -m)"
  selftest_slice "$helper" "$host" || return 1
  local other=arm64
  [ "$host" != arm64 ] || other=x86_64
  if arch "-$other" /usr/bin/true 2> /dev/null; then
    selftest_slice "$helper" "$other" || return 1
  elif [ "${MFC_REQUIRE_ALL_SLICES:-0}" = 1 ]; then
    echo "helper selftest cannot run the $other slice on this host"
    return 1
  else
    echo "NOTE: helper selftest not run for $other"
  fi
}

verify_dmg() {
  local dmg="$1"
  [ -f "$dmg" ] || { echo "missing dmg: $dmg"; return 1; }
  hdiutil verify "$dmg" > /dev/null
  MNT="$(mktemp -d)"
  hdiutil attach "$dmg" -readonly -nobrowse -noautoopen -mountpoint "$MNT" > /dev/null
  [ -d "$MNT/$APP_NAME.app" ] || { echo "app missing from mounted image"; return 1; }
  [ -L "$MNT/Applications" ] || { echo "Applications link missing from mounted image"; return 1; }
  [ -f "$MNT/Read Me First.txt" ] || { echo "Read Me First.txt missing from mounted image"; return 1; }
  verify_app "$MNT/$APP_NAME.app"
  selftest_helper "$MNT/$APP_NAME.app"
  detach
  echo "verified mounted image $dmg"
}

if [ "${1:-}" = "--verify-dmg" ]; then
  [ "$#" -eq 2 ] || { echo "usage: make-dmg.sh [--verify-dmg <file>]"; exit 2; }
  verify_dmg "$2"
  exit 0
fi
[ "$#" -eq 0 ] || { echo "usage: make-dmg.sh [--verify-dmg <file>]"; exit 2; }

[ -n "${SOURCE_DATE_EPOCH:-}" ] || { echo "SOURCE_DATE_EPOCH must be set to the commit time of the release"; exit 2; }
case "$SOURCE_DATE_EPOCH" in
  ''|*[!0-9]*) echo "SOURCE_DATE_EPOCH must be an integer"; exit 2 ;;
esac

[ -n "$VERSION" ] || { echo "cannot read the version from Info.plist"; exit 1; }
[ -d "$APP_SRC" ] || { echo "missing app: $APP_SRC"; exit 1; }
verify_app "$APP_SRC"

STAGE="$BUILD/dmg-stage"
DMG="$DIST/MFC-Desk-$VERSION-universal.dmg"
mkdir -p "$DIST"
rm -rf "$STAGE" "$DMG"
mkdir -p "$STAGE"
PARTIAL="$DMG"

ditto --noextattr --noqtn --norsrc "$APP_SRC" "$STAGE/$APP_NAME.app"
ln -s /Applications "$STAGE/Applications"

cat > "$STAGE/Read Me First.txt" <<'TXT'
MFC Desk - scan and print with the Brother MFC-7360N on a Mac
Author: FrankieMa77 - https://github.com/FrankieMa77/Brother-MFC-7360N
Not affiliated with, endorsed by or supported by Brother Industries.

INSTALL
1. Drag "MFC Desk" onto the "Applications" folder in this window.
2. Open MFC Desk from the Applications folder.

IF macOS SAYS IT COULD NOT VERIFY THE APP
MFC Desk is free and is not signed with a paid Apple developer account, so
macOS asks you to confirm it once.
1. Open MFC Desk. When macOS says it could not verify the app, choose "Done".
2. Open System Settings > Privacy & Security and scroll down to "Security".
3. Click "Open Anyway" next to MFC Desk, enter your password, then click "Open".
On macOS 15 and later, Control-click > Open no longer works for this.
On macOS 14 it still does.
Advanced alternative, in Terminal:
  xattr -dr com.apple.quarantine "/Applications/MFC Desk.app"

NEXT
Connect the printer with USB. Scanning works right away. To print, click
"Set up printer" in the app once; it asks for your administrator password.
More help: https://github.com/FrankieMa77/Brother-MFC-7360N

LICENSE
MFC Desk is public domain (The Unlicense). It bundles third-party programs that
keep their own licenses; see Contents/Resources/Licenses inside the app.
The corresponding source code is attached to the same release.
There is no warranty.

----------------------------------------------------------------------

MFC Desk - сканирование и печать на Brother MFC-7360N с Mac
Автор: FrankieMa77 - https://github.com/FrankieMa77/Brother-MFC-7360N
Не связано с Brother Industries, не одобрено и не поддерживается ею.

УСТАНОВКА
1. Перетащите "MFC Desk" на папку "Программы" (Applications) в этом окне.
2. Откройте MFC Desk из папки "Программы".

ЕСЛИ macOS ПИШЕТ, ЧТО НЕ МОЖЕТ ПРОВЕРИТЬ ПРИЛОЖЕНИЕ
MFC Desk бесплатно и не подписано платной учётной записью разработчика Apple,
поэтому macOS просит подтвердить запуск один раз.
1. Откройте MFC Desk. Когда macOS сообщит, что не может проверить приложение,
   нажмите "Готово".
2. Откройте Системные настройки > Конфиденциальность и безопасность и
   прокрутите вниз до раздела "Безопасность".
3. Нажмите "Всё равно открыть" рядом с MFC Desk, введите пароль и нажмите
   "Открыть".
В macOS 15 и новее Control-клик > Открыть для этого больше не работает.
В macOS 14 он ещё работает.
Для опытных пользователей, в Терминале:
  xattr -dr com.apple.quarantine "/Applications/MFC Desk.app"

ДАЛЬШЕ
Подключите принтер по USB. Сканирование работает сразу. Чтобы печатать, один
раз нажмите "Настроить принтер" в приложении; потребуется пароль
администратора.
Справка: https://github.com/FrankieMa77/Brother-MFC-7360N

ЛИЦЕНЗИЯ
MFC Desk передано в общественное достояние (The Unlicense). В приложение
входят сторонние программы с собственными лицензиями; см.
Contents/Resources/Licenses внутри приложения. Соответствующий исходный код
приложен к тому же выпуску. Гарантий нет.
TXT

STAMP="$(TZ=UTC date -r "$SOURCE_DATE_EPOCH" +%Y%m%d%H%M.%S)"
find "$STAGE" -exec env TZ=UTC touch -h -t "$STAMP" {} +

hdiutil create -volname "MFC Desk $VERSION" -srcfolder "$STAGE" -fs HFS+ -format UDZO -imagekey zlib-level=9 -ov "$DMG" > /dev/null
verify_dmg "$DMG"
cp "$MANIFEST" "$DIST/MFC-Desk-$VERSION-MANIFEST.txt"
echo "built $DMG"
