#!/bin/sh
set -eu
PATH=/usr/bin:/bin:/usr/sbin:/sbin
export PATH
umask 022

ROOT=""
TOOLS=""
while [ $# -gt 0 ]; do
  case "$1" in
    --root) [ $# -ge 2 ] || { echo "mfcdesk-setup: usage" >&2; exit 2; }; ROOT=$2; shift 2 ;;
    --tools) [ $# -ge 2 ] || { echo "mfcdesk-setup: usage" >&2; exit 2; }; TOOLS=$2; shift 2 ;;
    *) break ;;
  esac
done

die() {
  code=$1
  shift
  printf 'mfcdesk-setup: %s\n' "$*" >&2
  exit "$code"
}

if [ -n "$ROOT" ] || [ -n "$TOOLS" ]; then
  [ -n "$ROOT" ] && [ -n "$TOOLS" ] || die 2 "--root and --tools go together"
  case "$ROOT" in /*) ;; *) die 2 "--root must be absolute" ;; esac
  case "$TOOLS" in /*) ;; *) die 2 "--tools must be absolute" ;; esac
  LPADMIN=$TOOLS/lpadmin
  LPINFO=$TOOLS/lpinfo
  LPSTAT=$TOOLS/lpstat
  CUPSENABLE=$TOOLS/cupsenable
  CUPSACCEPT=$TOOLS/cupsaccept
  XATTR=$TOOLS/xattr
  OWNER=""
else
  LPADMIN=/usr/sbin/lpadmin
  LPINFO=/usr/sbin/lpinfo
  LPSTAT=/usr/bin/lpstat
  CUPSENABLE=/usr/sbin/cupsenable
  CUPSACCEPT=/usr/sbin/cupsaccept
  XATTR=/usr/bin/xattr
  OWNER="-o root -g wheel"
fi

HERE=$(cd "$(dirname "$0")" && pwd -P)
APP_CONTENTS=$(cd "$HERE/../.." && pwd -P)

BASE=/Library/Printers/MFCDesk
FILTER_DIR=$BASE/Filter
FILTER_RASTER=$FILTER_DIR/rastertobrlaser
FILTER_COMMAND=$FILTER_DIR/commandtobrpjl
PPD_DEST=/Library/Printers/PPDs/Contents/Resources/Brother-MFC-7360N-MFCDesk.ppd
SUPPORT=/Library/Application\ Support/MFCDesk
BACKUP_DIR=$SUPPORT/backup
RECEIPT=$SUPPORT/receipt.plist

SRC_RASTER=$APP_CONTENTS/Helpers/rastertobrlaser
SRC_COMMAND=$APP_CONTENTS/Helpers/commandtobrpjl
SRC_PPD=$HERE/Brother-MFC-7360N-MFCDesk.ppd
SRC_VERSION=$HERE/version

act() { printf '%s%s' "$ROOT" "$1"; }

STASH=""
ARMED=0
SWITCHED=0
CREATED=0
QUEUE=""
COUNTER=0

valid_queue() {
  case "$1" in *'
'*) return 1 ;; esac
  printf '%s' "$1" | /usr/bin/grep -Eq '^[A-Za-z0-9_][A-Za-z0-9_.-]{0,126}$'
}

valid_uri() {
  case "$1" in *'
'*) return 1 ;; esac
  printf '%s' "$1" | /usr/bin/grep -Eq '^usb://Brother/MFC-7360N(\?[A-Za-z0-9=&._%+-]*)?$'
}

track_file() {
  tracked=$1
  if [ -e "$tracked" ]; then
    COUNTER=$((COUNTER + 1))
    cp -p "$tracked" "$STASH/old.$COUNTER"
    printf '%s\t%s\n' "$COUNTER" "$tracked" >> "$STASH/map"
  else
    printf '%s\n' "$tracked" >> "$STASH/new"
  fi
}

make_dir() {
  if [ ! -d "$1" ]; then
    make_dir "$(dirname "$1")"
    mkdir "$1"
    printf '%s\n' "$1" >> "$STASH/dirs"
  fi
}

rollback() {
  if [ "$CREATED" = 1 ]; then
    "$LPADMIN" -x "$QUEUE" || true
  fi
  if [ "$SWITCHED" = 1 ] && [ -f "$STASH/prior.ppd" ]; then
    "$LPADMIN" -p "$QUEUE" -P "$STASH/prior.ppd" || true
  fi
  if [ -f "$STASH/map" ]; then
    while IFS="$(printf '\t')" read -r number path; do
      cp -p "$STASH/old.$number" "$path"
    done < "$STASH/map"
  fi
  if [ -f "$STASH/new" ]; then
    while IFS= read -r path; do
      rm -f "$path"
    done < "$STASH/new"
  fi
  if [ -f "$STASH/dirs" ]; then
    tail -r "$STASH/dirs" | while IFS= read -r path; do
      rmdir "$path" 2>/dev/null || true
    done
  fi
}

finish() {
  status=$?
  if [ "$ARMED" = 1 ] && [ "$status" -ne 0 ]; then
    ARMED=0
    rollback
  fi
  if [ -n "$STASH" ]; then
    rm -rf "$STASH"
  fi
}
trap finish EXIT

receipt_value() {
  /usr/bin/sed -n "s|^<key>$1</key><string>\(.*\)</string>\$|\1|p" "$2" | /usr/bin/head -n 1
}

receipt_files() {
  /usr/bin/sed -n 's|^<string>\(.*\)</string>$|\1|p' "$1"
}

receipt_created() {
  /usr/bin/grep -q '^<key>createdQueue</key><true/>$' "$1"
}

reject_link() {
  if [ -L "$(act "$1")" ]; then
    die 6 "refusing symlinked path $1"
  fi
}

check_links() {
  reject_link /Library/Printers/MFCDesk
  reject_link "$FILTER_DIR"
  reject_link "$FILTER_RASTER"
  reject_link "$FILTER_COMMAND"
  reject_link "$PPD_DEST"
  reject_link "$SUPPORT"
  reject_link "$BACKUP_DIR"
  reject_link "$RECEIPT"
}

cmd_install() {
  QUEUE=${1:-}
  uri=${2:--}
  valid_queue "$QUEUE" || die 3 "invalid queue name"
  if [ "$uri" != - ]; then
    valid_uri "$uri" || die 4 "invalid device URI"
  fi
  [ -f "$SRC_RASTER" ] && [ -f "$SRC_COMMAND" ] && [ -f "$SRC_PPD" ] || die 8 "payload missing"
  check_links

  version=0
  if [ -f "$SRC_VERSION" ]; then
    version=$(/usr/bin/head -n 1 "$SRC_VERSION")
  fi
  printf '%s' "$version" | /usr/bin/grep -Eq '^[0-9A-Za-z.+-]+$' || version=0

  receipt_path=$(act "$RECEIPT")
  prior_created=false
  prior_backup=""
  if [ -f "$receipt_path" ]; then
    prior_queue=$(receipt_value queue "$receipt_path")
    [ "$prior_queue" = "$QUEUE" ] || die 10 "installed for another queue, uninstall first"
    if receipt_created "$receipt_path"; then
      prior_created=true
    fi
    prior_backup=$(receipt_value backupPath "$receipt_path")
  fi

  if "$LPSTAT" -p "$QUEUE" > /dev/null 2>&1; then
    queue_exists=1
  else
    queue_exists=0
    if [ "$uri" = - ]; then
      uri=$("$LPINFO" -v 2> /dev/null | /usr/bin/awk '$2 ~ /^usb:\/\/Brother\/MFC-7360N/ {print $2; exit}')
      [ -n "$uri" ] || die 5 "MFC-7360N not found on USB"
      valid_uri "$uri" || die 5 "MFC-7360N not found on USB"
    fi
  fi

  STASH=$(mktemp -d "$ROOT/tmp/mfcdesk-setup.XXXXXX")
  ARMED=1

  make_dir "$(act "$FILTER_DIR")"
  make_dir "$(dirname "$(act "$PPD_DEST")")"
  make_dir "$(act "$BACKUP_DIR")"

  track_file "$(act "$FILTER_RASTER")"
  /usr/bin/install $OWNER -m 755 "$SRC_RASTER" "$(act "$FILTER_RASTER")"
  track_file "$(act "$FILTER_COMMAND")"
  /usr/bin/install $OWNER -m 755 "$SRC_COMMAND" "$(act "$FILTER_COMMAND")"
  track_file "$(act "$PPD_DEST")"
  /usr/bin/install $OWNER -m 644 "$SRC_PPD" "$(act "$PPD_DEST")"
  "$XATTR" -d com.apple.quarantine "$(act "$FILTER_RASTER")" 2> /dev/null || true
  "$XATTR" -d com.apple.quarantine "$(act "$FILTER_COMMAND")" 2> /dev/null || true

  created=$prior_created
  backup=$prior_backup
  if [ "$queue_exists" = 1 ]; then
    current=$(act "/etc/cups/ppd/$QUEUE.ppd")
    if [ -f "$current" ]; then
      cp -p "$current" "$STASH/prior.ppd"
      if [ -z "$backup" ] && [ "$created" = false ] && ! /usr/bin/grep -q "^\*cupsFilter.*$BASE/" "$current"; then
        backup=$BACKUP_DIR/$QUEUE.ppd
        track_file "$(act "$backup")"
        /usr/bin/install $OWNER -m 644 "$current" "$(act "$backup")"
      fi
    fi
    "$LPADMIN" -p "$QUEUE" -P "$(act "$PPD_DEST")" || die 7 "lpadmin failed"
    SWITCHED=1
  else
    "$LPADMIN" -p "$QUEUE" -E -v "$uri" -P "$(act "$PPD_DEST")" -o printer-is-shared=false || die 7 "lpadmin failed"
    CREATED=1
    created=true
  fi
  "$CUPSENABLE" "$QUEUE" || die 7 "cupsenable failed"
  "$CUPSACCEPT" "$QUEUE" || die 7 "cupsaccept failed"

  make_dir "$(act "$SUPPORT")"
  track_file "$receipt_path"
  {
    printf '%s\n' '<?xml version="1.0" encoding="UTF-8"?>'
    printf '%s\n' '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">'
    printf '%s\n' '<plist version="1.0">' '<dict>'
    printf '<key>version</key><string>%s</string>\n' "$version"
    printf '<key>queue</key><string>%s</string>\n' "$QUEUE"
    printf '<key>createdQueue</key><%s/>\n' "$created"
    if [ -n "$backup" ]; then
      printf '<key>backupPath</key><string>%s</string>\n' "$backup"
    fi
    printf '%s\n' '<key>files</key>' '<array>'
    printf '<string>%s</string>\n' "$FILTER_RASTER" "$FILTER_COMMAND" "$PPD_DEST"
    printf '%s\n' '</array>' '</dict>' '</plist>'
  } > "$receipt_path"

  ARMED=0
  echo "installed"
}

cmd_uninstall() {
  check_links
  receipt_path=$(act "$RECEIPT")
  [ -f "$receipt_path" ] || die 9 "nothing is installed"
  QUEUE=$(receipt_value queue "$receipt_path")
  valid_queue "$QUEUE" || die 3 "invalid queue name in receipt"
  receipt_files "$receipt_path" | while IFS= read -r listed; do
    case "$listed" in
      "$FILTER_RASTER" | "$FILTER_COMMAND" | "$PPD_DEST") ;;
      *) exit 1 ;;
    esac
  done || die 6 "receipt lists an unexpected path"
  backup=$(receipt_value backupPath "$receipt_path")
  if [ -n "$backup" ] && [ "$backup" != "$BACKUP_DIR/$QUEUE.ppd" ]; then
    die 6 "receipt lists an unexpected backup path"
  fi

  if "$LPSTAT" -p "$QUEUE" > /dev/null 2>&1; then
    if receipt_created "$receipt_path"; then
      "$LPADMIN" -x "$QUEUE" || die 7 "lpadmin failed"
    else
      [ -n "$backup" ] && [ -f "$(act "$backup")" ] || die 11 "previous driver backup is missing"
      "$LPADMIN" -p "$QUEUE" -P "$(act "$backup")" || die 7 "lpadmin failed"
    fi
  fi

  rm -f "$(act "$FILTER_RASTER")" "$(act "$FILTER_COMMAND")" "$(act "$PPD_DEST")"
  if [ -n "$backup" ]; then
    rm -f "$(act "$backup")"
  fi
  rm -f "$receipt_path"
  rmdir "$(act "$BACKUP_DIR")" "$(act "$SUPPORT")" "$(act "$FILTER_DIR")" "$(act "$BASE")" 2> /dev/null || true
  echo "uninstalled"
}

[ $# -ge 1 ] || die 2 "usage: setup.sh [--root DIR --tools DIR] install QUEUE [URI] | uninstall"
mode=$1
shift
case "$mode" in
  install) [ $# -ge 1 ] && [ $# -le 2 ] || die 2 "usage: install QUEUE [URI]"; cmd_install "$@" ;;
  uninstall) [ $# -eq 0 ] || die 2 "usage: uninstall"; cmd_uninstall ;;
  *) die 2 "unknown command" ;;
esac
