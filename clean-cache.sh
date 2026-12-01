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
