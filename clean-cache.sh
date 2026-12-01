#!/bin/bash
# clean-cache.sh
# Non-interactive web/development cache cleanup for macOS.
# Clears caches, build artifacts, package manager caches and runs maintenance.
#
# Usage: ./clean-cache.sh [--dry-run] [--yes] [--verbose]

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
source "$SCRIPT_DIR/lib/common.sh"

usage() {
  cat <<'EOF'
Web & development cache cleanup

Usage: ./clean-cache.sh [options]

Options:
  -n, --dry-run   Preview what would be removed without deleting anything
  -y, --yes       Assume "yes" (also enables privileged periodic maintenance)
  -v, --verbose   Show per-item details
      --schedule WHEN
                  Install automated cleanup via launchd: daily | weekly | off
  -h, --help      Show this help and exit
EOF
}

SCHEDULE=""
while [ $# -gt 0 ]; do
  case "$1" in
    -n|--dry-run) DRY_RUN=1 ;;
    -y|--yes)     ASSUME_YES=1 ;;
    -v|--verbose) VERBOSE=1 ;;
    --schedule)
      SCHEDULE="${2:-}"
      case "$SCHEDULE" in daily|weekly|off) ;; *)
        log_error "--schedule expects: daily | weekly | off"; exit 2 ;;
      esac
      shift
      ;;
    --schedule=*)
      SCHEDULE="${1#*=}"
      case "$SCHEDULE" in daily|weekly|off) ;; *)
        log_error "--schedule expects: daily | weekly | off"; exit 2 ;;
      esac
      ;;
    -h|--help) usage; exit 0 ;;
    *) log_error "Unknown option: $1"; exit 2 ;;
  esac
  shift
done

require_macos
detect_hardware

# ---------------------------------------------------------------------------
# launchd scheduling
# ---------------------------------------------------------------------------
schedule_label="com.harysrifai.maccleanup"
schedule_plist="$HOME/Library/LaunchAgents/$schedule_label.plist"
schedule_log="$HOME/Library/Logs/mac-cleanup.log"

uninstall_schedule() {
  if [ -f "$schedule_plist" ]; then
    launchctl bootout "gui/$(id -u)" "$schedule_plist" 2>/dev/null ||
      launchctl unload "$schedule_plist" 2>/dev/null
    rm -f "$schedule_plist"
    log_success "Removed scheduled cleanup."
  else
    log_info "No scheduled cleanup is installed."
  fi
}

install_schedule() {
  local when=$1 cal
  mkdir -p "$HOME/Library/LaunchAgents" "$HOME/Library/Logs"
  if [ "$when" = "daily" ]; then
    cal=$'    <key>Hour</key><integer>3</integer>\n    <key>Minute</key><integer>30</integer>'
  else
    cal=$'    <key>Weekday</key><integer>0</integer>\n    <key>Hour</key><integer>3</integer>\n    <key>Minute</key><integer>30</integer>'
  fi
  cat > "$schedule_plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$schedule_label</string>
  <key>ProgramArguments</key>
  <array>
    <string>/bin/bash</string>
    <string>$SCRIPT_DIR/clean-cache.sh</string>
    <string>--yes</string>
  </array>
  <key>EnvironmentVariables</key>
  <dict>
    <key>PATH</key>
    <string>/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin</string>
  </dict>
  <key>StartCalendarInterval</key>
  <dict>
$cal
  </dict>
  <key>RunAtLoad</key><false/>
  <key>StandardOutPath</key><string>$schedule_log</string>
  <key>StandardErrorPath</key><string>$schedule_log</string>
</dict>
</plist>
EOF
  launchctl bootout "gui/$(id -u)" "$schedule_plist" 2>/dev/null || true
  launchctl bootstrap "gui/$(id -u)" "$schedule_plist" 2>/dev/null ||
    launchctl load "$schedule_plist" 2>/dev/null
  log_success "Installed $when cleanup at 03:30. Log: $schedule_log"
}

if [ -n "$SCHEDULE" ]; then
  if [ "$SCHEDULE" = "off" ]; then
    if [ "$DRY_RUN" -eq 1 ]; then
      log_info "[dry-run] would remove scheduled cleanup"
    else
      uninstall_schedule
    fi
  else
    if [ "$DRY_RUN" -eq 1 ]; then
      log_info "[dry-run] would install $SCHEDULE cleanup at 03:30"
    else
      install_schedule "$SCHEDULE"
    fi
  fi
  exit 0
fi

device_header "Web & Development Cache Cleanup"
[ "$DRY_RUN" -eq 1 ] && log_warn "DRY-RUN mode: nothing will be deleted."

# 1. User application caches (protected session caches skipped)
clean_user_caches

# 2. Project build artifacts (only inside a project directory)
clean_project_builds

# 3. Package manager / toolchain caches
clean_dev_caches

# 4. Xcode build data
clean_xcode

# 5. Gradle (Android Studio)
clean_gradle

# 6. Homebrew
clean_homebrew

# 7. macOS periodic maintenance
echo
log_step "macOS periodic maintenance"
if [ "$DRY_RUN" -eq 1 ]; then
  log_info "[dry-run] would run: sudo periodic daily weekly monthly"
elif confirm "Run 'sudo periodic daily weekly monthly'?"; then
  if require_sudo; then
    sudo periodic daily weekly monthly
    log_success "Periodic maintenance complete."
  fi
else
  log_info "Periodic maintenance skipped."
fi

print_summary
