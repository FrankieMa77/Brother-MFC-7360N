#!/bin/bash
set -u

REPO=$(cd "$(dirname "$0")/.." && pwd -P)
SCRIPT=$REPO/app/AppResources/setup/setup.sh
FIX=$REPO/app/Fixtures/setup

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

PASS=0
FAIL=0
QUEUE=Brother_MFC_7360N
URI='usb://Brother/MFC-7360N?id=TEST'

check() {
  if eval "$2"; then
    PASS=$((PASS + 1))
  else
    FAIL=$((FAIL + 1))
    echo "FAIL: $CASE: $1"
  fi
}

snapshot() { (cd "$R" && find Library tmp -print 2> /dev/null | LC_ALL=C sort); }

fresh() {
  CASE=$1
  T=$WORK/$1
  R=$T/root
  TOOLS=$T/tools
  CTL=$T/ctl
  LOG=$T/calls.log
  APP=$T/app
  SETUP=$APP/Contents/Resources/setup
  mkdir -p "$R/Library/Printers/PPDs/Contents/Resources" "$R/Library/Application Support" "$R/etc/cups/ppd" "$R/tmp" "$TOOLS" "$CTL" "$SETUP" "$APP/Contents/Helpers"
  : > "$LOG"
  cp "$SCRIPT" "$SETUP/setup.sh"
  printf 'raster-v1\n' > "$APP/Contents/Helpers/rastertobrlaser"
  printf 'command-v1\n' > "$APP/Contents/Helpers/commandtobrpjl"
  printf '*PPD-Adobe: "4.3"\n*cupsFilter: "application/vnd.cups-raster 33 /Library/Printers/MFCDesk/Filter/rastertobrlaser"\n' > "$SETUP/Brother-MFC-7360N-MFCDesk.ppd"
  printf '1.0.0\n' > "$SETUP/version"
  : > "$CTL/devices"
  stub lpadmin 'echo "lpadmin $*" >> "$LOG"
[ ! -e "$CTL/fail-lpadmin" ] || exit 1
prev=""; q=""; ppd=""; create=0
for a in "$@"; do
  case "$prev" in -x) rm -f "$CTL/queue-$a"; exit 0 ;; -p) q=$a ;; -P) ppd=$a ;; esac
  [ "$a" != "-v" ] || create=1
  prev=$a
done
[ "$create" = 0 ] || : > "$CTL/queue-$q"
[ -z "$ppd" ] || cp "$ppd" "$ROOTDIR/etc/cups/ppd/$q.ppd"
exit 0'
  stub lpstat 'echo "lpstat $*" >> "$LOG"
[ -e "$CTL/queue-$2" ]'
  stub lpinfo 'echo "lpinfo $*" >> "$LOG"
cat "$CTL/devices"'
  stub cupsenable 'echo "cupsenable $*" >> "$LOG"
[ ! -e "$CTL/fail-cupsenable" ]'
  stub cupsaccept 'echo "cupsaccept $*" >> "$LOG"'
  stub xattr 'echo "xattr $*" >> "$LOG"'
  BASE_SNAPSHOT=$(snapshot)
}

stub() {
  {
    echo '#!/bin/sh'
    echo "LOG='$LOG'"
    echo "CTL='$CTL'"
    echo "ROOTDIR='$R'"
    echo "$2"
  } > "$TOOLS/$1"
  chmod 755 "$TOOLS/$1"
}

run() {
  OUT=$(/bin/sh "$SETUP/setup.sh" --root "$R" --tools "$TOOLS" "$@" 2>&1)
  RC=$?
}

add_device() { echo "direct $URI" > "$CTL/devices"; }
add_queue() { : > "$CTL/queue-$QUEUE"; cp "$FIX/$1" "$R/etc/cups/ppd/$QUEUE.ppd"; }
mode_of() { stat -f %Lp "$R$1"; }
calls() { cat "$LOG"; }

fresh install-create
add_device
run install "$QUEUE"
check "exit 0" '[ $RC -eq 0 ]'
check "filters installed" '[ -f "$R/Library/Printers/MFCDesk/Filter/rastertobrlaser" ] && [ -f "$R/Library/Printers/MFCDesk/Filter/commandtobrpjl" ]'
check "filter mode 755" '[ "$(mode_of /Library/Printers/MFCDesk/Filter/rastertobrlaser)" = 755 ]'
check "ppd mode 644" '[ "$(mode_of /Library/Printers/PPDs/Contents/Resources/Brother-MFC-7360N-MFCDesk.ppd)" = 644 ]'
check "quarantine stripped" 'calls | grep -q "^xattr -d com.apple.quarantine .*rastertobrlaser"'
check "lpinfo used" 'calls | grep -q "^lpinfo -v"'
check "queue created unshared" 'calls | grep -q "^lpadmin -p $QUEUE -E -v $URI -P .*Brother-MFC-7360N-MFCDesk.ppd -o printer-is-shared=false"'
check "enabled and accepting" 'calls | grep -q "^cupsenable $QUEUE" && calls | grep -q "^cupsaccept $QUEUE"'
RECEIPT="$R/Library/Application Support/MFCDesk/receipt.plist"
check "receipt created" 'grep -q "<key>createdQueue</key><true/>" "$RECEIPT" && grep -q "<key>queue</key><string>$QUEUE</string>" "$RECEIPT" && grep -q "<key>version</key><string>1.0.0</string>" "$RECEIPT"'
check "receipt lists files" '[ "$(grep -c "^<string>/Library/" "$RECEIPT")" = 3 ]'
check "receipt is a plist" '/usr/bin/plutil -lint "$RECEIPT" > /dev/null'
check "no backup for created queue" '[ -z "$(ls "$R/Library/Application Support/MFCDesk/backup")" ]'
check "stash removed" '[ -z "$(ls "$R/tmp")" ]'

CASE=upgrade-keeps-created
printf 'raster-v2\n' > "$APP/Contents/Helpers/rastertobrlaser"
printf '1.1.0\n' > "$SETUP/version"
: > "$LOG"
run install "$QUEUE"
check "upgrade exit 0" '[ $RC -eq 0 ]'
check "upgrade replaced filter" 'grep -q raster-v2 "$R/Library/Printers/MFCDesk/Filter/rastertobrlaser"'
check "upgrade switch not create" '! calls | grep -q -- " -v " && calls | grep -q "^lpadmin -p $QUEUE -P "'
check "upgrade keeps created flag" 'grep -q "<key>createdQueue</key><true/>" "$RECEIPT"'
check "upgrade new version" 'grep -q "<key>version</key><string>1.1.0</string>" "$RECEIPT"'
check "upgrade made no backup" '[ -z "$(ls "$R/Library/Application Support/MFCDesk/backup")" ]'

CASE=uninstall-created
: > "$LOG"
run uninstall
check "uninstall exit 0" '[ $RC -eq 0 ]'
check "queue removed" 'calls | grep -q "^lpadmin -x $QUEUE"'
check "root back to baseline" '[ "$(snapshot)" = "$BASE_SNAPSHOT" ]'

fresh install-switch
add_queue vendor-queue.ppd
mkdir -p "$R/Library/Printers/Brother/Filter"
echo vendor > "$R/Library/Printers/Brother/Filter/brlpdwrapperMFC7360N"
VENDOR_SUM=$(shasum "$R/Library/Printers/Brother/Filter/brlpdwrapperMFC7360N")
BASE_SNAPSHOT=$(snapshot)
run install "$QUEUE"
check "switch exit 0" '[ $RC -eq 0 ]'
check "switch uses lpadmin -P only" 'calls | grep -q "^lpadmin -p $QUEUE -P " && ! calls | grep -q -- " -v "'
check "switch does not call lpinfo" '! calls | grep -q "^lpinfo"'
BACKUP="$R/Library/Application Support/MFCDesk/backup/$QUEUE.ppd"
check "backup holds vendor ppd" 'cmp -s "$BACKUP" "$FIX/vendor-queue.ppd"'
RECEIPT="$R/Library/Application Support/MFCDesk/receipt.plist"
check "receipt switched" 'grep -q "<key>createdQueue</key><false/>" "$RECEIPT" && grep -q "<key>backupPath</key><string>/Library/Application Support/MFCDesk/backup/$QUEUE.ppd</string>" "$RECEIPT"'
check "vendor files untouched" '[ "$(shasum "$R/Library/Printers/Brother/Filter/brlpdwrapperMFC7360N")" = "$VENDOR_SUM" ]'

CASE=upgrade-keeps-backup
printf 'raster-v2\n' > "$APP/Contents/Helpers/rastertobrlaser"
run install "$QUEUE"
check "second install exit 0" '[ $RC -eq 0 ]'
check "backup kept once" 'cmp -s "$BACKUP" "$FIX/vendor-queue.ppd"'
check "receipt keeps backup path" 'grep -q "<key>backupPath</key>" "$RECEIPT"'

CASE=failing-upgrade-restores
printf 'raster-v3\n' > "$APP/Contents/Helpers/rastertobrlaser"
touch "$CTL/fail-lpadmin"
BEFORE=$(shasum "$R/Library/Printers/MFCDesk/Filter/rastertobrlaser" "$RECEIPT")
run install "$QUEUE"
check "failed upgrade exit 7" '[ $RC -eq 7 ]'
check "failed upgrade restores files" '[ "$(shasum "$R/Library/Printers/MFCDesk/Filter/rastertobrlaser" "$RECEIPT")" = "$BEFORE" ]'
rm -f "$CTL/fail-lpadmin"

CASE=uninstall-switched
: > "$LOG"
run uninstall
check "uninstall switched exit 0" '[ $RC -eq 0 ]'
check "backup restored" 'calls | grep -q "^lpadmin -p $QUEUE -P .*backup/$QUEUE.ppd"'
check "switched root back to baseline" '[ "$(snapshot)" = "$BASE_SNAPSHOT" ]'
check "vendor files still untouched" '[ "$(shasum "$R/Library/Printers/Brother/Filter/brlpdwrapperMFC7360N")" = "$VENDOR_SUM" ]'

fresh missing-device
run install "$QUEUE"
check "missing device exit 5" '[ $RC -eq 5 ]'
check "missing device changes nothing" '[ "$(snapshot)" = "$BASE_SNAPSHOT" ] && ! calls | grep -q "^lpadmin"'

fresh bad-device-listing
echo "direct usb://Other/Printer" > "$CTL/devices"
run install "$QUEUE"
check "foreign device ignored exit 5" '[ $RC -eq 5 ]'

fresh invalid-queue
for bad in 'bad name' '../x' 'a;rm -rf /' '-x' '' 'a
b' "$(printf 'a%.0s' $(seq 1 130))"; do
  run install "$bad" "$URI"
  check "invalid queue rejected: $bad" '[ $RC -eq 3 ]'
done
check "invalid queue changes nothing" '[ "$(snapshot)" = "$BASE_SNAPSHOT" ] && [ ! -s "$LOG" ]'

fresh invalid-uri
for bad in 'usb://Brother/MFC-7360N;reboot' 'ipp://host/printers/x' 'usb://Brother/MFC-7360N?a=$(id)' 'file:///etc/passwd'; do
  run install "$QUEUE" "$bad"
  check "invalid uri rejected: $bad" '[ $RC -eq 4 ]'
done
check "invalid uri changes nothing" '[ "$(snapshot)" = "$BASE_SNAPSHOT" ] && [ ! -s "$LOG" ]'

fresh explicit-uri
run install "$QUEUE" "$URI"
check "explicit uri exit 0" '[ $RC -eq 0 ]'
check "explicit uri skips lpinfo" '! calls | grep -q "^lpinfo" && calls | grep -q -- "-v $URI"'

fresh symlink-filter-dir
add_device
mkdir -p "$T/elsewhere"
ln -s "$T/elsewhere" "$R/Library/Printers/MFCDesk"
run install "$QUEUE"
check "symlinked dir exit 6" '[ $RC -eq 6 ]'
check "symlink target untouched" '[ -z "$(ls "$T/elsewhere")" ] && ! calls | grep -q "^lpadmin"'

fresh symlink-ppd
add_device
echo precious > "$T/target.ppd"
ln -s "$T/target.ppd" "$R/Library/Printers/PPDs/Contents/Resources/Brother-MFC-7360N-MFCDesk.ppd"
run install "$QUEUE"
check "symlinked ppd exit 6" '[ $RC -eq 6 ]'
check "symlinked ppd target intact" '[ "$(cat "$T/target.ppd")" = precious ]'

fresh symlink-receipt
add_device
mkdir -p "$R/Library/Application Support/MFCDesk"
echo precious > "$T/target.plist"
ln -s "$T/target.plist" "$R/Library/Application Support/MFCDesk/receipt.plist"
run uninstall
check "symlinked receipt exit 6" '[ $RC -eq 6 ]'
check "symlinked receipt target intact" '[ "$(cat "$T/target.plist")" = precious ]'

fresh failing-lpadmin-create
add_device
touch "$CTL/fail-lpadmin"
run install "$QUEUE"
check "failing lpadmin exit 7" '[ $RC -eq 7 ]'
check "failing lpadmin leaves nothing" '[ "$(snapshot)" = "$BASE_SNAPSHOT" ]'

fresh failing-enable-create
add_device
touch "$CTL/fail-cupsenable"
run install "$QUEUE"
check "failing cupsenable exit 7" '[ $RC -eq 7 ]'
check "created queue removed again" 'calls | grep -q "^lpadmin -x $QUEUE" && [ ! -e "$CTL/queue-$QUEUE" ]'
check "failing cupsenable leaves nothing" '[ "$(snapshot)" = "$BASE_SNAPSHOT" ]'

fresh failing-enable-switch
add_queue vendor-queue.ppd
BASE_SNAPSHOT=$(snapshot)
touch "$CTL/fail-cupsenable"
run install "$QUEUE"
check "failing switch exit 7" '[ $RC -eq 7 ]'
check "previous ppd re-applied" 'calls | grep -q "^lpadmin -p $QUEUE -P .*prior.ppd"'
check "failing switch leaves nothing" '[ "$(snapshot)" = "$BASE_SNAPSHOT" ]'

fresh payload-missing
add_device
rm "$APP/Contents/Helpers/commandtobrpjl"
run install "$QUEUE"
check "payload missing exit 8" '[ $RC -eq 8 ]'

fresh no-version-file
add_device
rm "$SETUP/version"
run install "$QUEUE"
check "no version file still installs" '[ $RC -eq 0 ] && grep -q "<key>version</key><string>0</string>" "$R/Library/Application Support/MFCDesk/receipt.plist"'

fresh uninstall-without-receipt
run uninstall
check "uninstall without receipt exit 9" '[ $RC -eq 9 ]'

fresh other-queue-installed
add_device
run install "$QUEUE"
run install Other_Queue "$URI"
check "other queue refused exit 10" '[ $RC -eq 10 ]'

fresh tampered-receipt
mkdir -p "$R/Library/Application Support/MFCDesk"
sed 's|/Library/Printers/MFCDesk/Filter/commandtobrpjl|/etc/passwd|' "$FIX/receipt-created.plist" > "$R/Library/Application Support/MFCDesk/receipt.plist"
run uninstall
check "tampered receipt exit 6" '[ $RC -eq 6 ]'
sed 's|/Library/Application Support/MFCDesk/backup/|/etc/|' "$FIX/receipt-switched.plist" > "$R/Library/Application Support/MFCDesk/receipt.plist"
run uninstall
check "tampered backup exit 6" '[ $RC -eq 6 ]'
sed 's|<string>Brother_MFC_7360N</string>|<string>a;b</string>|' "$FIX/receipt-created.plist" > "$R/Library/Application Support/MFCDesk/receipt.plist"
run uninstall
check "invalid receipt queue exit 3" '[ $RC -eq 3 ]'

fresh switched-without-backup
add_queue native-queue.ppd
mkdir -p "$R/Library/Application Support/MFCDesk"
cp "$FIX/receipt-switched.plist" "$R/Library/Application Support/MFCDesk/receipt.plist"
run uninstall
check "missing backup exit 11" '[ $RC -eq 11 ] && ! calls | grep -q "^lpadmin"'

fresh uninstall-queue-gone
add_device
run install "$QUEUE"
rm -f "$CTL/queue-$QUEUE"
: > "$LOG"
run uninstall
check "queue gone uninstall exit 0" '[ $RC -eq 0 ] && ! calls | grep -q "^lpadmin"'
check "queue gone root clean" '[ "$(snapshot)" = "$BASE_SNAPSHOT" ]'

fresh usage
for args in "" "frobnicate" "install" "install a b c" "uninstall x"; do
  run $args
  check "usage rejected: $args" '[ $RC -eq 2 ]'
done
OUT=$(/bin/sh "$SETUP/setup.sh" --root "$R" install "$QUEUE" 2>&1)
check "root without tools exit 2" '[ $? -eq 2 ]'
OUT=$(/bin/sh "$SETUP/setup.sh" --root 2>&1)
check "root without value exit 2" '[ $? -eq 2 ]'
OUT=$(/bin/sh "$SETUP/setup.sh" --tools 2>&1)
check "tools without value exit 2" '[ $? -eq 2 ]'
OUT=$(/bin/sh "$SETUP/setup.sh" --root rel --tools "$TOOLS" install "$QUEUE" 2>&1)
check "relative root exit 2" '[ $? -eq 2 ]'
OUT=$(/bin/sh "$SETUP/setup.sh" --root "$R" --tools rel install "$QUEUE" 2>&1)
check "relative tools exit 2" '[ $? -eq 2 ]'

CASE=static
check "sh -n" 'sh -n "$SCRIPT"'
check "no eval" '! grep -q "eval" "$SCRIPT"'
check "no comments besides shebang" '! grep -n "^[[:space:]]*#" "$SCRIPT" | grep -v "^1:#!"'
if command -v shellcheck > /dev/null 2>&1; then
  check "shellcheck" 'shellcheck -s sh "$SCRIPT"'
fi

echo "setup.sh tests: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
