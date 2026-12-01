#!/bin/bash
# m4-maintenance.sh
# Apple Silicon MacBook (Air & Pro) Maintenance & Diagnostics.
# Diagnoses performance, thermal state, battery/SSD health, and reclaims space.
#
# Usage: ./m4-maintenance.sh [--dry-run] [--yes] [--verbose]

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
source "$SCRIPT_DIR/lib/common.sh"

usage() {
  cat <<'EOF'
Apple Silicon MacBook (Air & Pro) Maintenance

Usage: ./m4-maintenance.sh [options]

Options:
  -n, --dry-run   Preview every cleanup action without deleting anything
  -y, --yes       Assume "yes" for all confirmation prompts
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

# ---------------------------------------------------------------------------
# Header
# ---------------------------------------------------------------------------
show_header() {
  if [ -t 1 ]; then clear 2>/dev/null; fi
  device_header "Apple Silicon MacBook Maintenance & Diagnostics (Air & Pro)"
  if [ "$DRY_RUN" -eq 1 ]; then
    log_warn "DRY-RUN mode: cleanup actions will be previewed only."
  fi
}

# ---------------------------------------------------------------------------
# [1] System diagnostics
# ---------------------------------------------------------------------------
show_diagnostics() {
  show_header
  echo -e "${BLUE}[1] System Diagnostics & Core Layout${NC}\n"

  local total perf eff
  total=$(sysctl -n hw.ncpu 2>/dev/null)
  perf=$(sysctl -n hw.perflevel0.physicalcpu 2>/dev/null || echo "?")
  eff=$(sysctl -n hw.perflevel1.physicalcpu 2>/dev/null || echo "?")

  log_info "Core layout"
  printf '   Total cores:        %s\n' "$total"
  printf '   Performance cores:  %s\n' "$perf"
  printf '   Efficiency cores:   %s\n' "$eff"

  local l2
  l2=$(sysctl -n hw.perflevel0.l2cachesize 2>/dev/null)
  if [ -n "$l2" ]; then
    printf '   P-core L2 cache:    %s MB\n' "$((l2 / 1024 / 1024))"
  fi

  echo
  log_info "Environment"
  printf '   Architecture:       %s\n' "$DEVICE_ARCH"
  printf '   Kernel:             %s\n' "$(uname -r)"
  printf '   Uptime:             %s\n' "$(uptime | sed 's/^ *//')"
  printf '   Load average:       %s\n' "$(sysctl -n vm.loadavg 2>/dev/null | tr -d '{}')"
  printf '   Thermal pressure:   %s\n' "$(memory_pressure_label)"

  if is_macbook_air; then
    echo
    log_info "This is a fanless MacBook Air: prolonged heavy CPU/GPU work throttles by design."
  elif is_macbook_pro; then
    echo
    log_info "This is a MacBook Pro: active cooling keeps sustained performance higher."
  fi

  press_enter
}

# ---------------------------------------------------------------------------
# [2] Memory & swap
# ---------------------------------------------------------------------------
show_memory_status() {
  show_header
  echo -e "${BLUE}[2] Memory & Swap Pressure Analysis${NC}\n"

  local vm page_size
  vm=$(vm_stat)
  page_size=$(pagesize)

  pages() {
    printf '%s\n' "$vm" | awk -v k="$1" 'index($0, k) == 1 { gsub(/\./, "", $NF); print $NF; exit }'
  }

  local free_p active_p inactive_p spec_p wired_p comp_p
  free_p=$(pages "Pages free")
  active_p=$(pages "Pages active")
  inactive_p=$(pages "Pages inactive")
  spec_p=$(pages "Pages speculative")
  wired_p=$(pages "Pages wired down")
  comp_p=$(pages "Pages stored in compressor")

  local gb=$((1024 * 1024 * 1024))
  local total_gb=${DEVICE_RAM_GB}
  local free_gb=$(( (free_p + spec_p) * page_size / gb ))
  local active_gb=$(( active_p * page_size / gb ))
  local inactive_gb=$(( inactive_p * page_size / gb ))
  local wired_gb=$(( wired_p * page_size / gb ))
  local comp_gb=$(( comp_p * page_size / gb ))

  log_info "Unified memory"
  printf '   Total installed:    %s GB\n' "$total_gb"
  printf '   Active:             %s GB\n' "$active_gb"
  printf '   Inactive:           %s GB\n' "$inactive_gb"
  printf '   Wired:              %s GB\n' "$wired_gb"
  printf '   Compressed:         %s GB\n' "$comp_gb"
  printf '   Free (incl. spec):  %s GB\n' "$free_gb"

  echo
  local level label
  level=$(sysctl -n kern.memorystatus_vm_pressure_level 2>/dev/null)
  label=$(memory_pressure_label)
  case "$label" in
    Normal)   printf '   Pressure level:     %s%s%s (level %s)\n' "$GREEN" "$label" "$NC" "${level:-?}" ;;
    Warning)  printf '   Pressure level:     %s%s%s (level %s)\n' "$YELLOW" "$label" "$NC" "${level:-?}" ;;
    Critical) printf '   Pressure level:     %s%s%s (level %s)\n' "$RED" "$label" "$NC" "${level:-?}" ;;
    *)        printf '   Pressure level:     %s (level %s)\n' "$label" "${level:-?}" ;;
  esac

  echo
  log_info "Swap (NVMe)"
  printf '   %s\n' "$(sysctl -n vm.swapusage 2>/dev/null)"

  echo
  log_info "Top memory consumers"
  ps -axo rss=,comm= 2>/dev/null | sort -rn | head -6 |
    while read -r kb cmd; do
      printf '   %6d MB  %s\n' $((kb / 1024)) "${cmd:0:70}"
    done

  press_enter
}

# ---------------------------------------------------------------------------
# [3] Battery & power
# ---------------------------------------------------------------------------
show_battery_health() {
  show_header
  echo -e "${BLUE}[3] Battery Health & Power Status${NC}\n"

  local sp condition capacity soc charging
  sp=$(system_profiler SPPowerDataType 2>/dev/null)
  condition=$(printf '%s\n' "$sp" | awk -F': ' '/Condition:/{print $2; exit}')
  capacity=$(printf '%s\n' "$sp" | awk -F': ' '/Maximum Capacity:/{print $2; exit}')
  soc=$(printf '%s\n' "$sp" | awk -F': ' '/State of Charge/{print $2; exit}')
  charging=$(printf '%s\n' "$sp" | awk -F': ' '/Charging:/{print $2; exit}')

  if [ -z "$condition" ] && [ -z "$capacity" ]; then
    log_warn "Could not read battery information (desktop Mac or restricted access?)."
    press_enter
    return
  fi

  local cycle raw design health
  cycle=$(battery_cycle_count)
  raw=$(battery_raw_max)
  design=$(battery_design_capacity)
  health=""
  if [ -n "$raw" ] && [ -n "$design" ] && [ "$design" -gt 0 ] 2>/dev/null; then
    health=$(( raw * 100 / design ))
  fi

  log_info "Battery health"
  printf '   Condition:          %s\n' "${condition:-N/A}"
  printf '   System capacity:    %s\n' "${capacity:-N/A}"
  [ -n "$health" ] && printf '   Measured health:    %s%% (raw %s / design %s mAh)\n' "$health" "$raw" "$design"
  printf '   Cycle count:        %s\n' "${cycle:-N/A}"
  printf '   State of charge:    %s%%\n' "${soc:-N/A}"
  printf '   Charging:           %s\n' "${charging:-N/A}"

  if [ -n "$cycle" ] && [ "$cycle" -ge 1000 ] 2>/dev/null; then
    log_warn "Cycle count is at/over 1000. Apple rates these cells ~80% capacity by 1000 cycles."
  elif [ -n "$cycle" ] && [ "$cycle" -ge 800 ] 2>/dev/null; then
    log_info "Cycle count is nearing the 1000-cycle service rating."
  fi

  echo
  log_info "Power source"
  pmset -g batt 2>/dev/null | sed 's/^/   /'
  printf '   Low Power Mode:     %s\n' "$(pmset -g 2>/dev/null | awk '/lowpowermode/{print $2; exit}')"

  press_enter
}

# ---------------------------------------------------------------------------
# [4] Disk & storage
# ---------------------------------------------------------------------------
show_disk_health() {
  show_header
  echo -e "${BLUE}[4] Disk & Storage Health${NC}\n"

  log_info "Volume usage (Data volume holds user files)"
  df -h / /System/Volumes/Data 2>/dev/null | sed 's/^/   /'

  echo
  log_info "SSD details & S.M.A.R.T."
  diskutil info / 2>/dev/null | grep -E "Device / Media Name|Protocol|SMART Status|Disk Size" | sed 's/^/   /'

  echo
  log_info "Largest items in home (may take a moment)"
  du -sk "$HOME"/* "$HOME"/.[!.]* 2>/dev/null | sort -rn | head -6 |
    while read -r kb path; do
      [ -z "$path" ] && continue
      printf '   %8s  %s\n' "$(human_bytes $((kb * 1024)))" "${path#$HOME/}"
    done

  echo
  storage_snapshot_report

  press_enter
}

# ---------------------------------------------------------------------------
# [5] Thermal
# ---------------------------------------------------------------------------
show_thermals() {
  show_header
  echo -e "${BLUE}[5] Thermal & Throttling Diagnostics${NC}\n"

  if is_macbook_air; then
    log_warn "Fanless MacBook Air: passive cooling. Sustained load triggers throttling to protect the chip."
  elif is_macbook_pro; then
    log_info "MacBook Pro with active cooling. Keep vents unobstructed for peak sustained performance."
  fi

  echo
  log_info "Thermal warning levels (pmset -g therm)"
  pmset -g therm 2>/dev/null | sed 's/^/   /'
  printf '   Memory pressure:    %s\n' "$(memory_pressure_label)"

  if device_has_fan; then
    echo
    if has_cmd powermetrics; then
      if confirm "Sample fan speed & CPU temperature now? (needs sudo)"; then
        if require_sudo; then
          log_info "Sampling SMC sensors..."
          sudo powermetrics --samplers smc -n 1 -i 200 2>/dev/null |
            grep -iE 'fan|temperature|throttl' | sed 's/^/   /' || log_warn "No fan data returned."
        fi
      fi
    else
      log_info "powermetrics not available; skipping fan sampling."
    fi
  fi

  press_enter
}

# ---------------------------------------------------------------------------
# [6] Rosetta 2 / translation
# ---------------------------------------------------------------------------
show_rosetta_status() {
  show_header
  echo -e "${BLUE}[6] Rosetta 2 & App Translation Status${NC}\n"

  if rosetta_installed; then
    log_success "Rosetta 2 is installed."
  else
    log_info "Rosetta 2 is not installed — the system is running native arm64 code only."
  fi

  echo
  log_info "Running processes executing Intel (x86_64) binaries"
  local running
  running=$(running_translated_processes)
  if [ -n "$running" ]; then
    printf '%s\n' "$running" | sed 's/^/   /'
    echo
    log_warn "Native arm64 apps use less power and battery. Look for Apple Silicon updates."
  else
    log_success "No translated Intel processes detected (native arm64)."
  fi

  echo
  log_info "Installed Intel-only apps (candidates for native updates)"
  local intel
  intel=$(installed_intel_apps)
  if [ -n "$intel" ]; then
    printf '%s\n' "$intel" | head -20 | sed 's/^/   /'
    local count
    count=$(printf '%s\n' "$intel" | wc -l | tr -d ' ')
    [ "$count" -gt 20 ] && printf '   ... and %s more\n' "$((count - 20))"
  else
    log_success "No Intel-only applications found."
  fi

  press_enter
}

# ---------------------------------------------------------------------------
# [S] Security & integrity
# ---------------------------------------------------------------------------
show_security() {
  show_header
  echo -e "${BLUE}[S] Security & Integrity Audit${NC}\n"
  security_audit
  echo
  log_info "Recommended: FileVault On, SIP enabled, Gatekeeper assessments enabled, Firewall on."
  press_enter
}

# ---------------------------------------------------------------------------
# [P] Performance & startup
# ---------------------------------------------------------------------------
show_performance() {
  show_header
  echo -e "${BLUE}[P] Performance & Startup Items${NC}\n"
  top_cpu_processes
  echo
  startup_items_report
  echo
  log_info "Too many agents? Review ~/Library/LaunchAgents and Login Items in System Settings."
  press_enter
}

# ---------------------------------------------------------------------------
# [N] Network
# ---------------------------------------------------------------------------
show_network() {
  show_header
  echo -e "${BLUE}[N] Network Information${NC}\n"
  network_info
  echo
  log_info "Use option 8 to flush the DNS cache if name resolution looks stale."
  press_enter
}

# ---------------------------------------------------------------------------
# [R] Rebuild system services
# ---------------------------------------------------------------------------
show_services() {
  show_header
  echo -e "${BLUE}[R] Rebuild System Services${NC}\n"
  log_info "QuickLook reset, Launch Services rebuild and Spotlight reindex."
  echo
  if confirm "Reset QuickLook thumbnails?"; then
    clean_quicklook_cache
  fi
  rebuild_launch_services
  reindex_spotlight
  press_enter
}

# ---------------------------------------------------------------------------
# [X] Export report
# ---------------------------------------------------------------------------
export_report() {
  show_header
  echo -e "${BLUE}[X] Export Diagnostics Report${NC}\n"
  local out
  if [ -d "$HOME/Desktop" ]; then
    out="$HOME/Desktop/mac-maintenance-report-$(date +%Y%m%d-%H%M%S).txt"
  else
    out="$PWD/mac-maintenance-report-$(date +%Y%m%d-%H%M%S).txt"
  fi
  {
    echo "MacBook Maintenance Report"
    echo "Generated: $(date)"
    echo
    echo "## System"
    sw_vers 2>/dev/null
    echo "Model: $DEVICE_MODEL_NAME ($DEVICE_MODEL_ID)"
    echo "Chip:  $DEVICE_CHIP  |  RAM: ${DEVICE_RAM_GB} GB  |  Arch: $DEVICE_ARCH"
    echo
    echo "## Battery"
    pmset -g batt 2>/dev/null
    echo "Cycle count: $(battery_cycle_count)"
    echo "Raw max / design: $(battery_raw_max) / $(battery_design_capacity) mAh"
    echo
    echo "## Storage"
    df -h /System/Volumes/Data 2>/dev/null
    diskutil info / 2>/dev/null | grep -E "SMART Status|Protocol|Container Free Space"
    echo
    echo "## Thermal"
    pmset -g therm 2>/dev/null
    echo "Memory pressure level: $(sysctl -n kern.memorystatus_vm_pressure_level 2>/dev/null)"
    echo
    echo "## Security"
    fdesetup status 2>/dev/null
    csrutil status 2>/dev/null
    spctl --status 2>/dev/null
    /usr/libexec/ApplicationFirewall/socketfilterfw --getglobalstate 2>/dev/null
    echo
    echo "## Startup"
    osascript -e 'tell application "System Events" to get the name of every login item' 2>/dev/null
    echo
    echo "## Network"
    route -n get default 2>/dev/null | grep -E "interface|gateway"
    scutil --dns 2>/dev/null | awk -F': ' '/nameserver\[/{print "nameserver " $2}' | sort -u
    echo
    echo "## Top CPU"
    ps -axo pcpu=,pid=,comm= 2>/dev/null | sort -rn | head -10
  } > "$out" 2>&1
  if [ -s "$out" ]; then
    log_success "Report written: $out"
  else
    log_error "Could not write report."
  fi
  press_enter
}

# ---------------------------------------------------------------------------
# [7] Safe cleanup
# ---------------------------------------------------------------------------
run_cleanup() {
  show_header
  echo -e "${BLUE}[7] Safe Caches & Shader Cleanup${NC}\n"

  log_info "Current sizes"
  printf '   User caches:      %s\n' "$(dir_human_size "$HOME/Library/Caches")"
  printf '   Metal shaders:    %s\n' "$(dir_human_size "$HOME/Library/Caches/com.apple.metal")"
  printf '   Xcode DerivedData:%s\n' "$(dir_human_size "$HOME/Library/Developer/Xcode/DerivedData")"

  echo
  if ! confirm "Run safe cleanup now?"; then
    log_info "Skipped."
    press_enter
    return
  fi

  clean_user_caches
  clean_metal_cache
  clean_quicklook_cache
  clean_xcode
  clean_dev_caches
  clean_homebrew
  clean_trash

  print_summary

  echo
  if confirm "Purge inactive RAM now? (needs sudo)"; then
    if [ "$DRY_RUN" -eq 1 ]; then
      log_info "[dry-run] would run: sudo purge"
    elif require_sudo; then
      sudo purge && log_success "Inactive memory purged."
    fi
  fi

  press_enter
}

# ---------------------------------------------------------------------------
# [C] Deep clean
# ---------------------------------------------------------------------------
run_deep_clean() {
  show_header
  echo -e "${BLUE}[C] Deep Clean (all categories)${NC}\n"
  log_warn "Deep clean removes build data, caches, backups and snapshots. Review carefully."
  if ! confirm "Continue with deep clean?"; then
    log_info "Skipped."
    press_enter
    return
  fi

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
  clean_diagnostic_reports
  clean_browser_caches

  print_summary
  press_enter
}

# ---------------------------------------------------------------------------
# [8] DNS
# ---------------------------------------------------------------------------
flush_dns() {
  show_header
  echo -e "${BLUE}[8] Flush DNS Cache${NC}\n"
  if [ "$DRY_RUN" -eq 1 ]; then
    log_info "[dry-run] would flush DNS cache (dscacheutil + mDNSResponder)"
    press_enter
    return
  fi
  if ! require_sudo; then press_enter; return; fi
  sudo dscacheutil -flushcache 2>/dev/null
  sudo killall -HUP mDNSResponder 2>/dev/null
  log_success "DNS cache flushed."
  press_enter
}

# ---------------------------------------------------------------------------
# [9] Updates
# ---------------------------------------------------------------------------
check_updates() {
  show_header
  echo -e "${BLUE}[9] Software & Homebrew Updates${NC}\n"

  log_info "macOS software updates"
  softwareupdate -l 2>&1 | sed 's/^/   /'

  echo
  if has_cmd brew; then
    log_info "Homebrew outdated packages"
    brew update >/dev/null 2>&1
    local outdated
    outdated=$(brew outdated 2>/dev/null)
    if [ -n "$outdated" ]; then
      printf '%s\n' "$outdated" | sed 's/^/   /'
      log_info "Run 'brew upgrade' to update them."
    else
      log_success "All Homebrew packages are up to date."
    fi
  else
    log_info "Homebrew is not installed."
  fi

  press_enter
}

# ---------------------------------------------------------------------------
# [A] Full report
# ---------------------------------------------------------------------------
run_all_diagnostics() {
  show_header
  echo -e "${BLUE}[A] Comprehensive Diagnostics Report${NC}\n"

  echo -e "${CYAN}-- CPU & Cores --${NC}"
  printf '   Chip:            %s\n' "$DEVICE_CHIP"
  printf '   Model:           %s (%s)\n' "$DEVICE_MODEL_NAME" "$DEVICE_MODEL_ID"
  printf '   P/E cores:       %s / %s (total %s)\n' \
    "$(sysctl -n hw.perflevel0.physicalcpu 2>/dev/null)" \
    "$(sysctl -n hw.perflevel1.physicalcpu 2>/dev/null)" \
    "$(sysctl -n hw.ncpu 2>/dev/null)"

  echo -e "\n${CYAN}-- Memory --${NC}"
  printf '   RAM:             %s GB\n' "$DEVICE_RAM_GB"
  printf '   Swap:            %s\n' "$(sysctl -n vm.swapusage 2>/dev/null)"
  printf '   Pressure:        %s\n' "$(memory_pressure_label)"

  echo -e "\n${CYAN}-- Battery --${NC}"
  local cycle raw design health
  cycle=$(battery_cycle_count); raw=$(battery_raw_max); design=$(battery_design_capacity)
  [ -n "$raw" ] && [ -n "$design" ] && [ "$design" -gt 0 ] 2>/dev/null && health=$(( raw * 100 / design ))
  printf '   Cycle count:     %s\n' "${cycle:-N/A}"
  printf '   Measured health: %s\n' "${health:+$health%}"
  pmset -g batt 2>/dev/null | tail -1 | sed 's/^/   /'

  echo -e "\n${CYAN}-- Storage --${NC}"
  df -h /System/Volumes/Data 2>/dev/null | tail -1 | awk '{printf "   Data: %s total, %s used, %s free (%s)\n", $2, $3, $4, $5}'
  diskutil info / 2>/dev/null | grep -E "SMART Status|Protocol" | sed 's/^/   /'

  echo -e "\n${CYAN}-- Thermal --${NC}"
  pmset -g therm 2>/dev/null | sed 's/^/   /'

  echo -e "\n${CYAN}-- Rosetta --${NC}"
  local running
  running=$(running_translated_processes)
  if [ -n "$running" ]; then
    printf '   Translated processes running: %s\n' "$(printf '%s\n' "$running" | wc -l | tr -d ' ')"
  else
    printf '   Translated processes running: 0 (native arm64)\n'
  fi

  echo
  security_audit
  echo
  startup_items_report
  echo
  network_info

  hr
  log_success "Report complete."
  press_enter
}

# ---------------------------------------------------------------------------
# Main menu
# ---------------------------------------------------------------------------
while true; do
  show_header
  echo -e "1. Quick System Diagnostics & Core Layout"
  echo -e "2. Memory & Swap Pressure Analysis"
  echo -e "3. Battery Health & Power Status"
  echo -e "4. Disk & Storage Health"
  echo -e "5. Thermal & Throttling Check"
  echo -e "6. Rosetta 2 & App Translation Check"
  echo -e "7. Safe Caches & Shader Cleanup"
  echo -e "8. Flush DNS Cache"
  echo -e "9. Check Software & Homebrew Updates"
  echo -e "S. Security & Integrity Audit"
  echo -e "P. Performance & Startup Items"
  echo -e "N. Network Information"
  echo -e "R. Rebuild System Services (QuickLook / LaunchServices / Spotlight)"
  echo -e "A. Compile Full Diagnostics Report"
  echo -e "X. Export Diagnostics Report to File"
  echo -e "C. Deep Clean (all categories)"
  echo -e "0. Exit"
  hr

  read -p "Select option: " choice

  case $choice in
    1) show_diagnostics ;;
    2) show_memory_status ;;
    3) show_battery_health ;;
    4) show_disk_health ;;
    5) show_thermals ;;
    6) show_rosetta_status ;;
    7) run_cleanup ;;
    8) flush_dns ;;
    9) check_updates ;;
    S|s) show_security ;;
    P|p) show_performance ;;
    N|n) show_network ;;
    R|r) show_services ;;
    X|x) export_report ;;
    A|a) run_all_diagnostics ;;
    C|c) run_deep_clean ;;
    0)
      echo -e "\n${GREEN}Exiting. Keep your MacBook running fast and cool.${NC}"
      break
      ;;
    *)
      log_error "Invalid selection."
      sleep 1
      ;;
  esac
done
