#!/bin/bash
# lib/common.sh
# Shared helpers for the mac-cleanup maintenance scripts.
# Target: macOS, Apple Silicon (M-series), bash 3.2+. Source it, do not run it.
#
#   SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
#   source "$SCRIPT_DIR/lib/common.sh"

# ---------------------------------------------------------------------------
# Colors (disabled when not a TTY or when NO_COLOR is set)
# ---------------------------------------------------------------------------
if [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; then
  RED=$'\033[0;31m'; GREEN=$'\033[0;32m'; YELLOW=$'\033[0;33m'
  BLUE=$'\033[0;34m'; PURPLE=$'\033[0;35m'; CYAN=$'\033[0;36m'
  BOLD=$'\033[1m'; DIM=$'\033[2m'; NC=$'\033[0m'
else
  RED=''; GREEN=''; YELLOW=''; BLUE=''; PURPLE=''; CYAN=''
  BOLD=''; DIM=''; NC=''
fi

# ---------------------------------------------------------------------------
# Run state (overridable through flags)
# ---------------------------------------------------------------------------
DRY_RUN=${DRY_RUN:-0}
ASSUME_YES=${ASSUME_YES:-0}
VERBOSE=${VERBOSE:-0}
FREED_BYTES=0

# Caches that hold live browser/OS session state and should be preserved.
CACHE_SKIP_RE='(^|/)(CloudKit|FamilyCircle|familycircled|com\.apple\.Safari(\.|$)|com\.apple\.containermanagerd|com\.apple\.homekit|com\.apple\.siriactionsd|com\.apple\.spotlight)'

# ---------------------------------------------------------------------------
# Logging
# ---------------------------------------------------------------------------
hr()          { printf '%s\n' "${DIM}----------------------------------------------------------------------${NC}"; }
log_info()    { printf '%s\n' "${BLUE}i${NC} $*"; }
log_success() { printf '%s\n' "${GREEN}OK${NC} $*"; }
log_warn()    { printf '%s\n' "${YELLOW}!!${NC} $*"; }
log_error()   { printf '%s\n' "${RED}xx${NC} $*" >&2; }
log_step()    { printf '\n%s\n' "${BOLD}${CYAN}> $*${NC}"; }
log_verbose() { [ "$VERBOSE" -eq 1 ] && printf '%s\n' "${DIM}   $*${NC}"; return 0; }

banner() {
  printf '\n%s\n' "${CYAN}======================================================================${NC}"
  printf '%s\n' "${BOLD}${BLUE}$1${NC}"
  printf '%s\n' "${CYAN}======================================================================${NC}"
}

press_enter() {
  if [ -t 0 ] && [ "$ASSUME_YES" -eq 0 ]; then
    printf '\n%s' "${DIM}Press Enter to continue...${NC}"
    read -r _
  fi
}

# ---------------------------------------------------------------------------
# Environment / hardware detection
# ---------------------------------------------------------------------------
has_cmd() { command -v "$1" >/dev/null 2>&1; }

require_macos() {
  if [ "$(uname)" != "Darwin" ]; then
    log_error "This tool only runs on macOS."
    exit 1
  fi
}

# Populates DEVICE_* globals. Call once at startup.
detect_hardware() {
  DEVICE_MODEL_NAME=$(system_profiler SPHardwareDataType 2>/dev/null | awk -F': ' '/Model Name/{print $2; exit}')
  DEVICE_MODEL_ID=$(sysctl -n hw.model 2>/dev/null)
  DEVICE_CHIP=$(sysctl -n machdep.cpu.brand_string 2>/dev/null)
  DEVICE_ARCH=$(uname -m)
  DEVICE_OS=$(sw_vers -productVersion 2>/dev/null)
  DEVICE_OS_BUILD=$(sw_vers -buildVersion 2>/dev/null)
  local mem_bytes
  mem_bytes=$(sysctl -n hw.memsize 2>/dev/null)
  DEVICE_RAM_GB=$(( ${mem_bytes:-0} / 1024 / 1024 / 1024 ))

  [ -z "$DEVICE_MODEL_NAME" ] && DEVICE_MODEL_NAME="${DEVICE_MODEL_ID:-Mac}"
  DEVICE_IS_AIR=0
  DEVICE_IS_PRO=0
  case "$DEVICE_MODEL_NAME" in *Air*) DEVICE_IS_AIR=1 ;; esac
  case "$DEVICE_MODEL_NAME" in *Pro*) DEVICE_IS_PRO=1 ;; esac
  DEVICE_IS_MACBOOK=0
  case "$DEVICE_MODEL_NAME" in *MacBook*) DEVICE_IS_MACBOOK=1 ;; esac
}

is_macbook_air() { [ "${DEVICE_IS_AIR:-0}" -eq 1 ]; }
is_macbook_pro() { [ "${DEVICE_IS_PRO:-0}" -eq 1 ]; }
device_has_fan() { [ "${DEVICE_IS_PRO:-0}" -eq 1 ]; }

device_header() {
  printf '%s\n' "${CYAN}======================================================================${NC}"
  printf '%s\n' "${BOLD}${BLUE}$1${NC}"
  printf '%s\n' "${CYAN}======================================================================${NC}"
  printf '%s\n' "${DIM}Device :${NC} ${DEVICE_MODEL_NAME} (${DEVICE_MODEL_ID})"
  printf '%s\n' "${DIM}Chip   :${NC} ${DEVICE_CHIP} | ${DEVICE_RAM_GB} GB RAM | ${DEVICE_ARCH}"
  printf '%s\n' "${DIM}macOS  :${NC} ${DEVICE_OS} (${DEVICE_OS_BUILD})"
  printf '%s\n' "${CYAN}----------------------------------------------------------------------${NC}"
}

# ---------------------------------------------------------------------------
# Prompting / flags
# ---------------------------------------------------------------------------
# confirm "Question?" -> 0 when the user agrees (or --yes was passed)
confirm() {
  local prompt=$1
  [ "$ASSUME_YES" -eq 1 ] && return 0
  [ -t 0 ] || return 1
  local ans
  printf '%s [y/N] ' "$prompt"
  read -r ans
  case "$ans" in
    y|Y|yes|YES|Yes) return 0 ;;
    *) return 1 ;;
  esac
}

# parse_common_flags "$@" -> exports DRY_RUN/ASSUME_YES.
# Returns 10 when help was requested, 2 for an unknown flag.
parse_common_flags() {
  while [ $# -gt 0 ]; do
    case "$1" in
      -n|--dry-run) DRY_RUN=1 ;;
      -y|--yes)     ASSUME_YES=1 ;;
      -v|--verbose) VERBOSE=1 ;;
      -h|--help)    return 10 ;;
      --)           shift; break ;;
      *)            return 2 ;;
    esac
    shift
  done
  return 0
}

# ---------------------------------------------------------------------------
# Sizes
# ---------------------------------------------------------------------------
# bytes_of <path> -> apparent size in bytes (0 when missing)
bytes_of() {
  [ -e "$1" ] || { echo 0; return; }
  du -sk "$1" 2>/dev/null | awk 'NR==1{printf "%.0f\n", $1*1024}'
}

human_bytes() {
  awk -v b="${1:-0}" 'BEGIN{
    split("B KB MB GB TB", u, " ");
    i = 1;
    while (b >= 1024 && i < 5) { b /= 1024; i++ }
    if (i == 1) printf "%d %s\n", b, u[i];
    else printf "%.1f %s\n", b, u[i];
  }'
}

dir_human_size() {
  if [ -e "$1" ]; then du -sh "$1" 2>/dev/null | awk '{print $1}'; else echo "n/a"; fi
}

free_bytes_root() { df -k / 2>/dev/null | awk 'NR==2{printf "%.0f\n", $4*1024}'; }
disk_free_human() { df -h / 2>/dev/null | awk 'NR==2{print $4}'; }

# ---------------------------------------------------------------------------
# Safe removal
# ---------------------------------------------------------------------------
# remove_tree <path> <label> - delete a path and account the freed bytes.
remove_tree() {
  local path=$1 label=${2:-$1} sz
  if [ ! -e "$path" ]; then
    log_verbose "skip (missing): $label"
    return 0
  fi
  sz=$(bytes_of "$path")
  if [ "$DRY_RUN" -eq 1 ]; then
    log_info "[dry-run] would remove $label ($(human_bytes "$sz"))"
    return 0
  fi
  rm -rf -- "$path" 2>/dev/null
  if [ -e "$path" ]; then
    log_warn "$label: could not fully remove (permissions?)"
  else
    FREED_BYTES=$((FREED_BYTES + sz))
    log_success "$label: freed $(human_bytes "$sz")"
  fi
}

# clean_dir_contents <dir> [skip-regex] [label] - clear contents, keep the dir.
clean_dir_contents() {
  local dir=$1 skip=${2:-} label=${3:-$1}
  if [ ! -d "$dir" ]; then
    log_verbose "skip (missing): $label"
    return 0
  fi

  local before after freed entry bytes=0 sz
  before=$(bytes_of "$dir")

  if [ "$DRY_RUN" -eq 1 ]; then
    while IFS= read -r entry; do
      [ -z "$entry" ] && continue
      if [ -n "$skip" ] && printf '%s' "${entry##*/}" | grep -Eq "$skip"; then continue; fi
      sz=$(bytes_of "$entry")
      bytes=$((bytes + sz))
    done < <(find "$dir" -mindepth 1 -maxdepth 1 -print 2>/dev/null)
    if [ "$bytes" -gt 0 ]; then
      log_info "[dry-run] $label: would free ~$(human_bytes "$bytes")"
    else
      log_verbose "[dry-run] $label: nothing to remove"
    fi
    return 0
  fi

  while IFS= read -r entry; do
    [ -z "$entry" ] && continue
    if [ -n "$skip" ] && printf '%s' "${entry##*/}" | grep -Eq "$skip"; then
      log_verbose "keep protected: ${entry##*/}"
      continue
    fi
    rm -rf -- "$entry" 2>/dev/null
  done < <(find "$dir" -mindepth 1 -maxdepth 1 -print 2>/dev/null)

  after=$(bytes_of "$dir")
  freed=$((before - after))
  [ "$freed" -lt 0 ] && freed=0
  FREED_BYTES=$((FREED_BYTES + freed))
  if [ "$freed" -gt 0 ]; then
    log_success "$label: freed $(human_bytes "$freed")"
  else
    log_verbose "$label: nothing to remove"
  fi
}

# require_sudo -> 0 when admin privileges are available (prompts once).
require_sudo() {
  [ "$DRY_RUN" -eq 1 ] && return 0
  if sudo -n true 2>/dev/null; then return 0; fi
  log_info "Administrator privileges are required for this step."
  if ! sudo -v; then
    log_error "sudo was not granted; skipping privileged step."
    return 1
  fi
  return 0
}

# ---------------------------------------------------------------------------
# Cleanup targets
# ---------------------------------------------------------------------------
clean_user_caches() {
  log_step "User application caches (~/Library/Caches)"
  clean_dir_contents "$HOME/Library/Caches" "$CACHE_SKIP_RE" "User cache"
}

clean_metal_cache() {
  log_step "Metal shader cache"
  clean_dir_contents "$HOME/Library/Caches/com.apple.metal" "" "Metal shader cache"
}

clean_quicklook_cache() {
  log_step "QuickLook thumbnail cache"
  remove_tree "$HOME/Library/Caches/com.apple.QuickLook.thumbnailcache" "QuickLook cache"
  if [ "$DRY_RUN" -eq 0 ] && has_cmd qlmanage; then
    qlmanage -r cache >/dev/null 2>&1 && log_success "QuickLook cache reset"
  fi
}

clean_user_logs() {
  log_step "User logs (~/Library/Logs)"
  clean_dir_contents "$HOME/Library/Logs" "" "User logs"
}

clean_trash() {
  log_step "Trash"
  clean_dir_contents "$HOME/.Trash" "" "Trash"
}

clean_downloads() {
  log_step "Downloads"
  clean_dir_contents "$HOME/Downloads" "" "Downloads"
}

clean_xcode() {
  log_step "Xcode caches & build data"
  remove_tree "$HOME/Library/Developer/Xcode/DerivedData" "Xcode DerivedData"
  remove_tree "$HOME/Library/Developer/Xcode/Archives" "Xcode Archives"
  remove_tree "$HOME/Library/Developer/Xcode/iOS DeviceSupport" "Xcode iOS DeviceSupport"
  remove_tree "$HOME/Library/Developer/Xcode/watchOS DeviceSupport" "Xcode watchOS DeviceSupport"
  remove_tree "$HOME/Library/Developer/Xcode/tvOS DeviceSupport" "Xcode tvOS DeviceSupport"
  remove_tree "$HOME/Library/Developer/CoreSimulator/Caches" "CoreSimulator caches"
}

clean_simulators() {
  log_step "iOS simulators"
  if has_cmd xcrun; then
    if [ "$DRY_RUN" -eq 1 ]; then
      log_info "[dry-run] would delete unavailable iOS simulators"
    else
      xcrun simctl delete unavailable >/dev/null 2>&1 && log_success "Removed unavailable iOS simulators"
    fi
  else
    log_verbose "xcrun not available"
  fi
}

clean_ios_backups() {
  log_step "iOS device backups"
  clean_dir_contents "$HOME/Library/Application Support/MobileSync/Backup" "" "iOS backups"
}

clean_gradle() {
  log_step "Gradle caches"
  clean_dir_contents "$HOME/.gradle/caches" "" "Gradle cache"
}

clean_maven() {
  log_step "Maven cache"
  clean_dir_contents "$HOME/.m2/repository" "" "Maven repository cache"
}

clean_dev_caches() {
  log_step "Developer package manager caches"
  if has_cmd npm; then
    if [ "$DRY_RUN" -eq 1 ]; then log_info "[dry-run] npm cache clean"; else
      npm cache clean --force >/dev/null 2>&1 && log_success "npm cache cleaned"; fi
  fi
  if has_cmd pnpm; then
    if [ "$DRY_RUN" -eq 1 ]; then log_info "[dry-run] pnpm store prune"; else
      pnpm store prune >/dev/null 2>&1 && log_success "pnpm store pruned"; fi
  fi
  if has_cmd yarn; then
    if [ "$DRY_RUN" -eq 1 ]; then log_info "[dry-run] yarn cache clean"; else
      yarn cache clean >/dev/null 2>&1 && log_success "yarn cache cleaned"; fi
  fi
  if has_cmd bun; then
    if [ "$DRY_RUN" -eq 1 ]; then log_info "[dry-run] bun pm cache rm"; else
      bun pm cache rm >/dev/null 2>&1 && log_success "bun cache cleared"; fi
  fi
  if has_cmd pip3; then
    if [ "$DRY_RUN" -eq 1 ]; then log_info "[dry-run] pip3 cache purge"; else
      pip3 cache purge >/dev/null 2>&1 && log_success "pip cache purged"; fi
  fi
  if has_cmd uv; then
    if [ "$DRY_RUN" -eq 1 ]; then log_info "[dry-run] uv cache clean"; else
      uv cache clean >/dev/null 2>&1 && log_success "uv cache cleaned"; fi
  fi
  if has_cmd go; then
    if [ "$DRY_RUN" -eq 1 ]; then log_info "[dry-run] go clean -cache"; else
      go clean -cache >/dev/null 2>&1 && log_success "Go build cache cleaned"; fi
  fi
}

clean_homebrew() {
  log_step "Homebrew"
  if ! has_cmd brew; then log_verbose "Homebrew not installed"; return 0; fi
  if [ "$DRY_RUN" -eq 1 ]; then
    log_info "[dry-run] brew cleanup --prune=all"
    return 0
  fi
  local before after freed
  before=$(bytes_of "$HOME/Library/Caches/Homebrew")
  brew cleanup --prune=all >/dev/null 2>&1
  after=$(bytes_of "$HOME/Library/Caches/Homebrew")
  freed=$((before - after)); [ "$freed" -lt 0 ] && freed=0
  FREED_BYTES=$((FREED_BYTES + freed))
  log_success "Homebrew cleanup (approx $(human_bytes "$freed"))"
}

clean_adobe_caches() {
  log_step "Adobe caches"
  remove_tree "$HOME/Library/Application Support/Adobe/Common/Media Cache Files" "Adobe media cache"
  remove_tree "$HOME/Library/Application Support/Adobe/Common/Media Cache" "Adobe media cache (legacy)"
}

clean_microsoft_caches() {
  log_step "Microsoft caches"
  remove_tree "$HOME/Library/Application Support/Microsoft/Teams/Cache" "Microsoft Teams cache"
  remove_tree "$HOME/Library/Containers/com.microsoft.teams2/Data/Library/Caches" "Microsoft Teams (new) cache"
  remove_tree "$HOME/Library/Group Containers/UBF8T346G9.Office/Library/Caches" "Microsoft Office cache"
}

clean_docker() {
  log_step "Docker"
  if ! has_cmd docker; then log_verbose "Docker not installed"; return 0; fi
  if ! docker info >/dev/null 2>&1; then
    log_warn "Docker daemon is not running; skipping."
    return 0
  fi
  if [ "$DRY_RUN" -eq 1 ]; then
    log_info "[dry-run] docker system prune -a -f"
    return 0
  fi
  if docker system prune -a -f >/dev/null 2>&1; then
    log_success "Docker pruned (unused images/containers/networks)"
  else
    log_warn "Docker prune failed"
  fi
}

clean_project_builds() {
  # Removes common JS build artifacts in the current directory.
  log_step "Project build artifacts (current directory)"
  if [ ! -f "./package.json" ]; then
    log_verbose "No package.json here; skipping project builds."
    return 0
  fi
  local d
  for d in .next .nuxt dist build .turbo .angular/cache node_modules/.vite node_modules/.cache; do
    [ -e "$d" ] && remove_tree "$d" "build artifact $d"
  done
}

clean_garageband_loops() {
  log_step "GarageBand loops"
  local gb="/Library/Application Support/GarageBand"
  if [ ! -d "$gb" ]; then log_verbose "GarageBand not installed"; return 0; fi
  log_warn "Removing GarageBand loops empties the Loop Browser until re-downloaded."
  if ! confirm "Remove GarageBand loop content?"; then log_info "Skipped."; return 0; fi
  if [ "$DRY_RUN" -eq 1 ]; then
    log_info "[dry-run] would remove GarageBand loops ($(human_bytes "$(bytes_of "$gb/Apple Loops")"))"
    return 0
  fi
  if ! require_sudo; then return 0; fi
  local before after freed
  before=$(bytes_of "$gb")
  sudo rm -rf -- "$gb/Apple Loops" "$gb/Instrument Library" 2>/dev/null
  after=$(bytes_of "$gb")
  freed=$((before - after)); [ "$freed" -lt 0 ] && freed=0
  FREED_BYTES=$((FREED_BYTES + freed))
  log_success "GarageBand loops: freed $(human_bytes "$freed")"
}

clean_tm_snapshots() {
  log_step "Local Time Machine snapshots"
  if ! has_cmd tmutil; then log_verbose "tmutil unavailable"; return 0; fi
  local names
  names=$(tmutil listlocalsnapshots / 2>/dev/null | grep -E '^com\.apple\.TimeMachine\..*\.local$')
  if [ -z "$names" ]; then
    log_success "No local snapshots to remove."
    return 0
  fi
  printf '%s\n' "$names" | sed 's/^/   /'
  if [ "$DRY_RUN" -eq 1 ]; then
    log_info "[dry-run] would delete $(printf '%s\n' "$names" | wc -l | tr -d ' ') snapshot(s)"
    return 0
  fi
  if ! confirm "Delete all local Time Machine snapshots?"; then log_info "Skipped."; return 0; fi
  if ! require_sudo; then return 0; fi
  local snap date
  while IFS= read -r snap; do
    [ -z "$snap" ] && continue
    date=${snap#com.apple.TimeMachine.}
    date=${date%.local}
    if sudo tmutil deletelocalsnapshots "$date" >/dev/null 2>&1; then
      log_success "deleted snapshot $date"
    else
      log_warn "failed to delete snapshot $date"
    fi
  done <<< "$names"
}

# ---------------------------------------------------------------------------
# Diagnostics
# ---------------------------------------------------------------------------
memory_pressure_label() {
  local level
  level=$(sysctl -n kern.memorystatus_vm_pressure_level 2>/dev/null)
  case "$level" in
    1) echo "Normal" ;;
    2) echo "Warning" ;;
    4) echo "Critical" ;;
    *) echo "Unknown (${level:-n/a})" ;;
  esac
}

rosetta_installed() { [ -d /Library/Apple/usr/libexec/oah ]; }

# Lists installed Intel-only apps (Kind: Intel) from system_profiler.
installed_intel_apps() {
  system_profiler SPApplicationsDataType 2>/dev/null | awk '
    /^    [^ ].*:$/ { app=$0; sub(/^    /, "", app); sub(/:$/, "", app) }
    /Kind: Intel/ { if (app != "") print app }
  '
}

# Lists running processes that are executing x86_64-only binaries.
running_translated_processes() {
  if ps -axo pid,comm,sysctl.proc_translated >/dev/null 2>&1; then
    ps -axo pid,comm,sysctl.proc_translated 2>/dev/null | awk 'NR>1 && $NF==1 { $NF=""; print }'
    return
  fi
  # macOS 27 removed the ps keyword; inspect running app binaries instead.
  ps -axo pid,comm 2>/dev/null | awk 'NR>1 && $2 ~ /^\/Applications/{print $1"\t"substr($2,1,220)}' |
  while IFS="$(printf '\t')" read -r pid path; do
    [ -z "$path" ] && continue
    out=$(file -b "$path" 2>/dev/null)
    case "$out" in
      *x86_64*) case "$out" in *arm64*) : ;; *) printf 'PID %s  %s\n' "$pid" "$path" ;; esac ;;
    esac
  done
}

battery_cycle_count() {
  ioreg -rn AppleSmartBattery 2>/dev/null |
    grep -o '"CycleCount"[[:space:]]*=[[:space:]]*[0-9]*' | sed 's/[^0-9]//g' | head -1
}

battery_raw_max() {
  ioreg -rn AppleSmartBattery 2>/dev/null |
    grep -o '"AppleRawMaxCapacity"[[:space:]]*=[[:space:]]*[0-9]*' | sed 's/[^0-9]//g' | head -1
}

battery_design_capacity() {
  ioreg -rn AppleSmartBattery 2>/dev/null |
    grep -o '"DesignCapacity"[[:space:]]*=[[:space:]]*[0-9]*' | sed 's/[^0-9]//g' | head -1
}

# ---------------------------------------------------------------------------
# Summary
# ---------------------------------------------------------------------------
print_summary() {
  hr
  if [ "$DRY_RUN" -eq 1 ]; then
    log_info "Dry-run complete. Nothing was deleted."
  else
    log_success "Reclaimed this run: $(human_bytes "$FREED_BYTES")"
  fi
  log_info "Free space on /: $(disk_free_human)"
  printf '%s\n' "${CYAN}======================================================================${NC}"
}
