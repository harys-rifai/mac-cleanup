#!/bin/bash
# mac-cleanup.sh
# Interactive housekeeping for macOS (MacBook Air & Pro friendly).
# Category-by-category cleanup with size previews, confirmations and dry-run.
#
# Usage: ./mac-cleanup.sh [--dry-run] [--yes] [--verbose]

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
source "$SCRIPT_DIR/lib/common.sh"

usage() {
  cat <<'EOF'
Interactive macOS cleanup

Usage: ./mac-cleanup.sh [options]

Options:
  -n, --dry-run   Preview each action without deleting anything
  -y, --yes       Assume "yes" for confirmation prompts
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

show_menu() {
  if [ -t 1 ]; then clear 2>/dev/null; fi
  device_header "Mac Cleanup Options (Air & Pro)"
  [ "$DRY_RUN" -eq 1 ] && log_warn "DRY-RUN mode: nothing will be deleted."
  echo -e " 1. System Cache (~/Library/Caches)"
  echo -e " 2. Downloads Folder"
  echo -e " 3. Trash"
  echo -e " 4. Xcode DerivedData & build data"
  echo -e " 5. Android Studio / Gradle Cache"
  echo -e " 6. Docker (unused images/containers)"
  echo -e " 7. Homebrew Cache"
  echo -e " 8. User Log Files"
  echo -e " 9. Node Modules (current project)"
  echo -e "10. iOS Simulators"
  echo -e "11. iOS Device Backups"
  echo -e "12. Dev Package Caches (npm/yarn/pnpm/bun/pip/uv/go)"
  echo -e "13. Local Time Machine Snapshots"
  echo -e "14. GarageBand Loops"
  echo -e " A. All-in-One (safe cleanup)"
  echo -e " D. Deep Clean (all categories)"
  echo -e " 0. Exit"
  hr
}

show_size() { printf '   %-34s %s\n' "$1" "$(dir_human_size "$2")"; }

while true; do
  show_menu
  read -p "Select category: " choice

  case $choice in
    1)
      show_size "System cache:" "$HOME/Library/Caches"
      if confirm "Clear user application caches?"; then clean_user_caches; fi
      press_enter
      ;;
    2)
      show_size "Downloads:" "$HOME/Downloads"
      if confirm "Delete ALL files in ~/Downloads?"; then clean_downloads; fi
      press_enter
      ;;
    3)
      show_size "Trash:" "$HOME/.Trash"
      if confirm "Empty the Trash?"; then clean_trash; fi
      press_enter
      ;;
    4)
      show_size "Xcode DerivedData:" "$HOME/Library/Developer/Xcode/DerivedData"
      show_size "Xcode DeviceSupport:" "$HOME/Library/Developer/Xcode/iOS DeviceSupport"
      if confirm "Clear Xcode build data?"; then clean_xcode; fi
      press_enter
      ;;
    5)
      show_size "Gradle caches:" "$HOME/.gradle/caches"
      if confirm "Clear Gradle caches?"; then clean_gradle; fi
      press_enter
      ;;
    6)
      if has_cmd docker && docker info >/dev/null 2>&1; then
        docker system df 2>/dev/null | sed 's/^/   /'
        if confirm "Prune all unused Docker data?"; then clean_docker; fi
      else
        log_info "Docker is not installed or not running."
      fi
      press_enter
      ;;
    7)
      if has_cmd brew; then
        brew cleanup -n 2>/dev/null | sed 's/^/   /'
        if confirm "Run Homebrew cleanup?"; then clean_homebrew; fi
      else
        log_info "Homebrew is not installed."
      fi
      press_enter
      ;;
    8)
      show_size "User logs:" "$HOME/Library/Logs"
      if confirm "Clear user logs (~/Library/Logs)?"; then clean_user_logs; fi
      press_enter
      ;;
    9)
      if [ -d "./node_modules" ]; then
        show_size "node_modules:" "./node_modules"
        if confirm "Remove ./node_modules?"; then remove_tree "./node_modules" "node_modules"; fi
      else
        log_info "No node_modules folder in the current directory."
      fi
      press_enter
      ;;
    10)
      show_size "CoreSimulator caches:" "$HOME/Library/Developer/CoreSimulator/Caches"
      if confirm "Remove unavailable simulators and caches?"; then clean_simulators; fi
      press_enter
      ;;
    11)
      show_size "iOS backups:" "$HOME/Library/Application Support/MobileSync/Backup"
      if confirm "Remove iOS device backups?"; then clean_ios_backups; fi
      press_enter
      ;;
    12)
      if confirm "Clear developer package manager caches?"; then clean_dev_caches; fi
      press_enter
      ;;
    13)
      clean_tm_snapshots
      press_enter
      ;;
    14)
      clean_garageband_loops
      press_enter
      ;;
    A|a)
      if confirm "Run All-in-One safe cleanup?"; then
        clean_user_caches
        clean_quicklook_cache
        clean_xcode
        clean_dev_caches
        clean_homebrew
        clean_trash
        print_summary
      fi
      press_enter
      ;;
    D|d)
      log_warn "Deep clean removes build data, backups and snapshots."
      if confirm "Continue with Deep Clean?"; then
        clean_user_caches
        clean_metal_cache
        clean_quicklook_cache
        clean_user_logs
        clean_xcode
        clean_simulators
        clean_ios_backups
        clean_gradle
        clean_maven
        clean_dev_caches
        clean_homebrew
        clean_docker
        clean_trash
        if confirm "Also empty ~/Downloads?"; then clean_downloads; fi
        clean_tm_snapshots
        print_summary
      fi
      press_enter
      ;;
    0)
      echo -e "\n${GREEN}Done.${NC}"
      break
      ;;
    *)
      log_error "Invalid choice."
      sleep 1
      ;;
  esac
done
