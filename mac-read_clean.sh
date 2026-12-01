#!/bin/bash
# mac-read_clean.sh
# Read-only disk audit for macOS, then optional hand-off to the interactive cleaner.
# Reports how much space each cleanup category can reclaim.
#
# Usage: ./mac-read_clean.sh [--verbose] [--yes]

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
source "$SCRIPT_DIR/lib/common.sh"

usage() {
  cat <<'EOF'
Disk cleanup audit (read-only)

Usage: ./mac-read_clean.sh [options]

Options:
  -y, --yes       Auto-launch the cleaner after the audit
  -v, --verbose   Show per-item details
  -h, --help      Show this help and exit
EOF
}

parse_common_flags "$@"
case $? in
  10) usage; exit 0 ;;
  2)  log_error "Unknown option. Use --help."; exit 2 ;;
esac

require_macos
detect_hardware

device_header "Disk Cleanup Audit (read-only)"

TOTAL=0

scan() {
  local label=$1 path=$2
  [ -e "$path" ] || return 0
  local b
  b=$(bytes_of "$path")
  TOTAL=$((TOTAL + b))
  printf '   %-40s %10s\n' "$label" "$(human_bytes "$b")"
}

log_info "Reclaimable categories"
scan "User application caches"        "$HOME/Library/Caches"
scan "Metal shader cache"             "$HOME/Library/Caches/com.apple.metal"
scan "QuickLook thumbnails"           "$HOME/Library/Caches/com.apple.QuickLook.thumbnailcache"
scan "Downloads"                      "$HOME/Downloads"
scan "Trash"                          "$HOME/.Trash"
scan "User logs"                      "$HOME/Library/Logs"
scan "Xcode DerivedData"              "$HOME/Library/Developer/Xcode/DerivedData"
scan "Xcode iOS DeviceSupport"        "$HOME/Library/Developer/Xcode/iOS DeviceSupport"
scan "CoreSimulator caches"           "$HOME/Library/Developer/CoreSimulator/Caches"
scan "iOS device backups"             "$HOME/Library/Application Support/MobileSync/Backup"
scan "Gradle caches"                  "$HOME/.gradle/caches"
scan "Maven repository"               "$HOME/.m2/repository"
scan "Homebrew cache"                 "$HOME/Library/Caches/Homebrew"
scan "GarageBand loops"               "/Library/Application Support/GarageBand"
scan "Project node_modules (here)"    "./node_modules"

echo
if has_cmd docker && docker info >/dev/null 2>&1; then
  log_info "Docker reclaimable (docker system df)"
  docker system df 2>/dev/null | sed 's/^/   /'
  echo
fi

if has_cmd tmutil; then
  local_snaps=$(tmutil listlocalsnapshots / 2>/dev/null | grep -c -E '^com\.apple\.TimeMachine\..*\.local$')
  printf '   %-40s %10s\n' "Local Time Machine snapshots" "$local_snaps snapshot(s)"
  echo
fi

hr
log_success "Total reclaimable (dirs above): $(human_bytes "$TOTAL")"
log_info "Free space now: $(disk_free_human) on /"
hr
log_info "For safe deletion use: ./mac-cleanup.sh (or ./m4-maintenance.sh option 7/C)."

echo
if confirm "Launch the interactive cleaner now?"; then
  if [ "$DRY_RUN" -eq 1 ]; then
    exec "$SCRIPT_DIR/mac-cleanup.sh" --dry-run
  else
    exec "$SCRIPT_DIR/mac-cleanup.sh"
  fi
fi
