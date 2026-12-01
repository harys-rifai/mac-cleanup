# Mac Cleanup & Maintenance (MacBook Air / Pro)

A set of bash tools to diagnose, maintain and reclaim space on macOS, tuned for
Apple Silicon MacBook Air (fanless) and MacBook Pro (active cooling) on recent
macOS releases.

All feature scripts share a single helper library, `lib/common.sh`, which provides
colors, logging, hardware detection, safe deletion, freed-space accounting and
Air/Pro-aware diagnostics. Keep the `lib/` folder next to the scripts.

---

## Scripts

| Script | Type | Purpose |
| --- | --- | --- |
| `m4-maintenance.sh` | Interactive menu | Full Air/Pro tool: CPU/GPU core layout, memory pressure, battery wear, SSD/S.M.A.R.T., thermal + fan, Rosetta 2, and cleanup. |
| `mac-cleanup.sh` | Interactive menu | Category-by-category cleaner with size previews, confirmations and dry-run. |
| `mac-read_clean.sh` | Read-only audit | Reports how much space each category can reclaim, then optionally launches the cleaner. |
| `clean-cache.sh` | Non-interactive | One-shot web/dev cache cleanup (caches, build artifacts, package managers, Xcode, Gradle, Homebrew). |
| `maintenance.sh` | Non-interactive | Quick health snapshot + DNS flush, update check, Adobe/Microsoft caches, large-file report. |
| `push.sh` | Helper | Push the repo to GitHub. |
| `lib/common.sh` | Library | Shared helpers sourced by the scripts above. Do not run directly. |

---

## Requirements

- macOS on Apple Silicon (M-series). Most checks also work on Intel Macs.
- `bash` 3.2+ (the system bash is sufficient; no Homebrew bash required).
- Some steps (DNS flush, RAM purge, system-level caches, periodic maintenance)
  need `sudo` and will prompt once when required.

Make the scripts executable once:

```bash
chmod +x *.sh
```

---

## Common flags

The feature scripts accept a consistent set of flags:

| Flag | Meaning |
| --- | --- |
| `-n`, `--dry-run` | Preview every action; nothing is deleted and no `sudo` is used. |
| `-y`, `--yes` | Assume "yes" for confirmation prompts (useful for automation). |
| `-v`, `--verbose` | Show per-item details. |
| `-h`, `--help` | Show usage. |

> Tip: always start with `--dry-run` on a new machine to review what would be removed.

---

## m4-maintenance.sh (flagship)

```bash
./m4-maintenance.sh              # interactive menu
./m4-maintenance.sh --dry-run    # preview cleanup items
```

Menu:

1. Quick System Diagnostics & Core Layout (P/E cores, caches, uptime, load)
2. Memory & Swap Pressure Analysis (unified memory, numeric pressure level, top consumers)
3. Battery Health & Power Status (condition, measured health, cycle count, low power mode)
4. Disk & Storage Health (APFS usage, S.M.A.R.T., largest home items)
5. Thermal & Throttling Check (Air/Pro-aware; samples fan/temperature on Pro via `powermetrics`)
6. Rosetta 2 & App Translation Check (running Intel processes + installed Intel-only apps)
7. Safe Caches & Shader Cleanup (caches, Metal shaders, QuickLook, Xcode, package managers, Homebrew, Trash)
8. Flush DNS Cache
9. Check Software & Homebrew Updates
- S. Security & Integrity Audit (FileVault, SIP, Gatekeeper, Firewall, XProtect)
- P. Performance & Startup Items (top CPU, login items, launch agents, Spotlight)
- N. Network Information (interface, IP, DNS servers)
- R. Rebuild System Services (QuickLook, Launch Services, Spotlight reindex)
- A. Compile Full Diagnostics Report
- X. Export Diagnostics Report to a file
- C. Deep Clean (all categories, including simulators, iOS backups, Gradle/Maven, Docker, snapshots, crash reports, browser caches)

### Air vs Pro behavior

- **MacBook Air (fanless):** shows guidance that sustained CPU/GPU load throttles by
  design; fan sampling is skipped.
- **MacBook Pro (active cooling):** offers to sample fan RPM and die temperature via
  `powermetrics` (needs `sudo`) and reminds you to keep vents clear.

### Battery notes

Cycle count and measured health are read from `ioreg` (works on recent macOS where
`system_profiler` output has changed). Apple rates these cells to ~80% capacity by
1000 cycles; the tool warns as you approach or pass that.

---

## mac-cleanup.sh (interactive cleaner)

```bash
./mac-cleanup.sh
./mac-cleanup.sh --dry-run
```

Categories (each shows the size first, then asks to confirm):

```
 1. System Cache (~/Library/Caches)
 2. Downloads Folder
 3. Trash
 4. Xcode DerivedData & build data
 5. Android Studio / Gradle Cache
 6. Docker (unused images/containers)
 7. Homebrew Cache
 8. User Log Files
 9. Node Modules (current project)
10. iOS Simulators
11. iOS Device Backups
12. Dev Package Caches (npm/yarn/pnpm/bun/pip/uv/go)
13. Local Time Machine Snapshots
14. GarageBand Loops
 A. All-in-One (safe cleanup)
 D. Deep Clean (all categories)
 0. Exit
```

Protected caches (Safari session data, CloudKit, container-manager, HomeKit,
Spotlight, Siri) are preserved automatically.

---

## mac-read_clean.sh (audit first, clean second)

```bash
./mac-read_clean.sh
```

Prints the reclaimable size of every category plus a total, shows Docker usage and
the number of local Time Machine snapshots, then offers to launch `mac-cleanup.sh`.
This replaces the old snapshot/GarageBand logic with the corrected, confirmed
implementations in the shared library.

---

## clean-cache.sh (non-interactive dev cleanup)

```bash
./clean-cache.sh --dry-run
./clean-cache.sh
```

Clears user caches (protected sessions skipped), project build artifacts
(`.next`, `dist`, `.turbo`, `node_modules/.vite`, ...) **only when a `package.json`
is present in the current directory**, package manager caches
(npm/yarn/pnpm/bun/pip/uv/go), Xcode build data, Gradle, Homebrew, and can run
`sudo periodic daily weekly monthly`.

### Automate cleanup

```bash
./clean-cache.sh --schedule weekly   # install a LaunchAgent (runs 03:30)
./clean-cache.sh --schedule daily
./clean-cache.sh --schedule off      # remove the schedule
```

Installs `~/Library/LaunchAgents/com.harysrifai.maccleanup.plist` and logs to
`~/Library/Logs/mac-cleanup.log`.

---

## maintenance.sh (quick health + maintenance)

```bash
./maintenance.sh
./maintenance.sh --dry-run --no-updates
```

Health snapshot (battery cycles/health, memory pressure, disk free, thermal),
security audit (FileVault, SIP, Gatekeeper, Firewall, XProtect), startup items and
Spotlight status, network info, DNS flush, macOS update check, Adobe/Microsoft
media caches, crash-report cleanup, a large-file report (>1 GB in home), disk
usage with APFS snapshot info, and an optional `sudo purge`.

`--no-updates` skips the potentially slow `softwareupdate -l` check.

---

## Safety

- Every destructive action is either previewed (`--dry-run`), confirmed, or both.
- Empty globs are never expanded; operations run against real paths only.
- Build artifacts are only removed inside a directory that contains `package.json`.
- System-level steps use `sudo` and are skipped in dry-run mode.
- The scripts are provided as-is; review before running with `--yes` or `sudo`.

## Contributing

Fork the repository and open a pull request for improvements.

## License

MIT
