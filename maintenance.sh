#!/bin/bash
# maintenance.sh
# Additional MacBook maintenance: health snapshot, DNS, updates, app caches.
# Works on MacBook Air and MacBook Pro (Apple Silicon and Intel).
#
# Usage: ./maintenance.sh [--dry-run] [--yes] [--no-updates] [--verbose]

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
source "$SCRIPT_DIR/lib/common.sh"

SKIP_UPDATES=0

usage() {
  cat <<'EOF'
Additional MacBook maintenance

Usage: ./maintenance.sh [options]

Options:
  -n, --dry-run     Preview cleanup actions without deleting anything
  -y, --yes         Assume "yes" for confirmation prompts
      --no-updates  Skip the macOS software update check
  -v, --verbose     Show per-item details
  -h, --help        Show this help and exit
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    -n|--dry-run)   DRY_RUN=1 ;;
    -y|--yes)       ASSUME_YES=1 ;;
    -v|--verbose)   VERBOSE=1 ;;
    --no-updates)   SKIP_UPDATES=1 ;;
    -h|--help)      usage; exit 0 ;;
    *)              log_error "Unknown option: $1"; exit 2 ;;
  esac
  shift
done

require_macos
detect_hardware

device_header "MacBook Maintenance (Air & Pro)"
[ "$DRY_RUN" -eq 1 ] && log_warn "DRY-RUN mode: nothing will be deleted."

# ---------------------------------------------------------------------------
# 1. Hardware health snapshot
# ---------------------------------------------------------------------------
echo
log_step "Hardware health snapshot"

local_cycle=$(battery_cycle_count)
local_raw=$(battery_raw_max)
local_design=$(battery_design_capacity)
health=""
if [ -n "$local_raw" ] && [ -n "$local_design" ] && [ "$local_design" -gt 0 ] 2>/dev/null; then
  health=$(( local_raw * 100 / local_design ))
fi

printf '   Battery cycles:    %s\n' "${local_cycle:-N/A}"
printf '   Battery health:    %s\n' "${health:+$health%}"
printf '   Memory pressure:   %s\n' "$(memory_pressure_label)"
printf '   Disk free:         %s\n' "$(disk_free_human)"
if pmset -g therm 2>/dev/null | grep -q "No thermal warning"; then
  printf '   Thermal warnings:  none recorded\n'
else
  printf '   Thermal warnings:  reported (run m4-maintenance.sh option 5)\n'
fi

if is_macbook_air; then
  log_info "Fanless MacBook Air: avoid sustained heavy workloads while charging in warm rooms."
elif is_macbook_pro; then
  log_info "MacBook Pro: keep vents clear for best sustained performance."
fi

# ---------------------------------------------------------------------------
# 2. Security & integrity
# ---------------------------------------------------------------------------
echo
security_audit

# ---------------------------------------------------------------------------
# 3. Startup & background items
# ---------------------------------------------------------------------------
echo
startup_items_report

# ---------------------------------------------------------------------------
# 4. Network
# ---------------------------------------------------------------------------
echo
network_info

# ---------------------------------------------------------------------------
# 5. DNS cache
# ---------------------------------------------------------------------------
echo
log_step "DNS cache"
if [ "$DRY_RUN" -eq 1 ]; then
  log_info "[dry-run] would flush DNS cache (dscacheutil + mDNSResponder)"
elif require_sudo; then
  sudo dscacheutil -flushcache 2>/dev/null
  sudo killall -HUP mDNSResponder 2>/dev/null
  log_success "DNS cache flushed."
fi

# ---------------------------------------------------------------------------
# 6. Software updates
# ---------------------------------------------------------------------------
echo
log_step "macOS software updates"
if [ "$SKIP_UPDATES" -eq 1 ]; then
  log_info "Skipped (--no-updates)."
elif has_cmd softwareupdate; then
  softwareupdate -l 2>&1 | sed 's/^/   /'
else
  log_warn "softwareupdate not available."
fi

# ---------------------------------------------------------------------------
# 7. App caches (Adobe / Microsoft)
# ---------------------------------------------------------------------------
echo
if [ -d "$HOME/Library/Application Support/Adobe" ]; then
  if confirm "Clear Adobe media caches?"; then
    clean_adobe_caches
  else
    log_info "Adobe caches skipped."
  fi
else
  log_verbose "No Adobe cache found."
fi

if [ -d "$HOME/Library/Application Support/Microsoft" ] ||
   [ -d "$HOME/Library/Containers/com.microsoft.teams2" ]; then
  if confirm "Clear Microsoft app caches?"; then
    clean_microsoft_caches
  else
    log_info "Microsoft caches skipped."
  fi
else
  log_verbose "No Microsoft cache found."
fi

# ---------------------------------------------------------------------------
# 8. Crash & diagnostic reports
# ---------------------------------------------------------------------------
echo
if confirm "Clear crash/diagnostic reports?"; then
  clean_diagnostic_reports
else
  log_info "Diagnostic reports skipped."
fi

# ---------------------------------------------------------------------------
# 9. Large files (>1 GB) in home
# ---------------------------------------------------------------------------
echo
log_step "Large files (>1 GB) in home"
large=$(find "$HOME" -type f -size +1G -print 2>/dev/null | head -10)
if [ -n "$large" ]; then
  printf '%s\n' "$large" | while IFS= read -r f; do
    printf '   %8s  %s\n' "$(human_bytes "$(bytes_of "$f")")" "$f"
  done
else
  log_success "No files larger than 1 GB found."
fi

# ---------------------------------------------------------------------------
# 10. Disk usage
# ---------------------------------------------------------------------------
echo
log_step "Disk usage (all volumes)"
df -h 2>/dev/null | sed 's/^/   /'
echo
storage_snapshot_report

# ---------------------------------------------------------------------------
# 11. Optional: purge inactive RAM
# ---------------------------------------------------------------------------
echo
if confirm "Purge inactive RAM? (needs sudo)"; then
  if [ "$DRY_RUN" -eq 1 ]; then
    log_info "[dry-run] would run: sudo purge"
  elif require_sudo; then
    sudo purge && log_success "Inactive memory purged."
  fi
fi

print_summary
