---
name: mumu-manager-cli
description: "Interactive PowerShell menu for managing MuMu Emulator instances via MuMuManager.exe. Features: instance control, app management, device spoofing, SIM operator change, virtual environments, FPS control, auto-update with integrity verification, code signing, VirusTotal integration."
---

# MuMuManager CLI Menu

## Purpose
Interactive PowerShell menu for managing your own MuMu Emulator instances locally.
All operations run locally through the official `MuMuManager.exe`.

## Project Structure
```
mumu-menu.ps1           # Main script (version lives in $scriptVer, line 73)
mumu-menu.cjs           # JavaScript engine (zero deps): --status/--list/--json, --start/--stop/--restart, --watch, --ps
mumu-menu.cmd           # Double-click launcher: mumu-menu.ps1 with -ExecutionPolicy Bypass for that process only (repo-only, not in the deployed set)
bootstrap-update.ps1    # Standalone updater/recovery path (ships inside every release ZIP)
update-readme.ps1       # Regenerates the menu block in README.md
README.md               # Documentation + changelog (what's-new + version table)
relnotes.md             # Release notes (top section must match .version / $scriptVer)
SECURITY.md             # Security policy, threat model, endpoint table, Sigma FP analysis
RELEASE-RUNBOOK.md      # Release pipeline runbook + Release guard + CDN sync docs
ISSUE-DRAFT.md          # Historical roadmap / issue draft
.version                # Install marker, not the reported version: the menu reads it and
                        # aligns it to $scriptVer (BOM-less, e.g. v10.4.170)
tests/
  mumu-menu.Tests.ps1   # Pester suite (650+ tests; the repo-file-dependent test is tagged RepoFiles)
  run-pester.ps1        # Test runner
  test-bootstrap-update.ps1
  test-changelog-sync.ps1  # relnotes = .version = scriptVer = package.json/lockfile + README table sync
  test-dependency-overrides.ps1 # package.json override floors vs package-lock.json + npm audit scan (no package table: a new advisory fails on its own)
  test-deployed-layout.ps1 # Repo-vs-install drift guard: suite inside a fixture with ONLY the deployed files, both engines, RepoFiles excluded
  test-installed-smoke.ps1 # Installed-copy smoke (-TargetDir): version sources agree, its own [RL] lists the tag, its bootstrap verifies the release ZIP
  test-github-hosts.ps1   # Fixture test for scripts/fix-github-hosts.ps1 (TEMP hosts copy; never touches the real hosts file)
  test-github-hosts-logon.ps1 # Fixture test for the logon wrapper + installer (stub checker, TEMP LOCALAPPDATA)
scripts/
  fix-github-hosts.ps1    # Keeps the 3 GitHub hosts entries correct (api.github.com -> 140.82.121.6 fixed; both Copilot hosts -> live tunnel fake-IP resolved at run time, 198.18.0.0/15 only); check-only by default, -Apply makes a timestamped backup. Repo-only, not shipped.
  check-github-hosts-logon.ps1 # Logon wrapper: check-only, logs to %LOCALAPPDATA%\MuMuManager-CLI-Menu\github-hosts-check.log, popup only on failure. Repo-only, not shipped.
  install-github-hosts-check.ps1 # Installs/removes the MuMuManager-GitHubHostsCheck logon task (COM API, PT30S delay). Repo-only, not shipped.
PSScriptAnalyzerSettings.psd1
.github/workflows/
  release.yml           # Tag-driven release; on main push derives tag from $scriptVer
  tests.yml             # Pester matrix: PS 5.1 + pwsh on pinned Pester 5.7.1, plus a preinstalled-Pester canary, plus a deployed-layout fixture leg (.github/actions/pester-unit), plus the installed-copy smoke leg (release gate)
  lint.yml              # actionlint for workflow files
  changelog-check.yml   # README/relnotes/.version consistency gate
  sync-readme.yml       # Auto-sync README menu block after script changes
  sync-version.yml      # Auto-sync .version from $scriptVer
  security-scan.yml     # PSScriptAnalyzer -> SARIF -> code scanning
  virustotal.yml        # Post-release VT scan, appends verdicts to the release body
  release-guard.yml     # Weekly release audit (assets + VT verdicts + .version match)
  cdn-sync.yml          # Purges the jsDelivr @main mirror cache on push / weekly / manual
  sync-archil.yml       # Auto-sync shipped files to Archil disk on push / Release / manual (secrets ARCHIL_API_KEY, ARCHIL_DISK_ID)
```

## Requirements
- Windows 10/11
- PowerShell 5.1+
- MuMu Emulator 6.x (minimum v4.0.0.3179)
- `MuMuManager.exe` at: `C:\Program Files\Netease\MuMuPlayer\nx_main\MuMuManager.exe`
- Optional: GitHub token (menu `[K]`) for higher API rate limits; VirusTotal API key (menu `[VK]`)
- Optional: Node.js 18+ for the JavaScript engine (`node mumu-menu.cjs`) — PowerShell remains the full-feature engine

## Installation
```powershell
# Quick run (one command):
irm https://raw.githubusercontent.com/genrihx2/MuMuManager-CLI-Menu/main/mumu-menu.ps1 -OutFile $env:TEMP\mumu-menu.ps1; & $env:TEMP\mumu-menu.ps1

# Or git clone:
git clone https://github.com/genrihx2/MuMuManager-CLI-Menu.git   # creates .\MuMuManager-CLI-Menu
cd .\MuMuManager-CLI-Menu        # mumu-menu.ps1 is here, not in the parent folder
.\mumu-menu.ps1                 # if the execution policy blocks this, double-click mumu-menu.cmd

# Or bootstrap into an existing folder (also the recovery path):
.\bootstrap-update.ps1 <target-dir>

# JavaScript engine (same folder, zero npm deps, any cwd):
node mumu-menu.cjs              # interactive JS menu
node mumu-menu.cjs --status     # instance table (--json for machine output)
node mumu-menu.cjs --watch      # network + updater watcher (read-only)
node mumu-menu.cjs --ps         # complete PowerShell menu
```

Both engines ship in every install: the JS entry implements status, instance control
(launch/shutdown/restart) and the network/updater watcher natively, and hands every
other operation over to `mumu-menu.ps1`, which stays the reference implementation.

## Menu Commands
### Instances
- `[1]` Show emulator info — `[2-5]` Launch / Shutdown / Restart / Create
- `[C]` Clone — `[X]` Delete — `[N]` Rename

### Apps and settings
- `[6]` List installed apps — `[7]` Show settings
- `[RT]` Enable / disable root (instance) — `[VE]` Virtual environment (enable/disable/remove)
- `[FPS]` Set frame rate (30/60/90/120/144/240/uncapped, per-instance overview)
- `[8]` Install APK — `[AK]` Install APKM (split bundle) — `[9]` Uninstall app — `[G]` View logs

### Batch
- `[B]` Launch all — `[D]` Shutdown all — `[R]` Restart all — `[I]` Install APK to all

### Window
- `[W]` Show all windows — `[H]` Hide all — `[L]` Layout windows
- `[L]` asks for the per-row count (2-6, Enter = 3, `a` = MuMu `layout_window`) and arranges the running
  player windows over the screen work area (margin = gap = 10 px, left to right, top to bottom).
  Sizing is shrink-to-fit: `scale = min(1, (W-2M-(C-1)G)/(C*w), (H-2M-(R-1)G)/(R*h))` with
  `C = min(cols, N)` and `R = ceil(N/C)`. The base `w`/`h` is the window size MuMu saves for the instance
  (`<vms>/<instance>/configs/customer_config.json`, `setting.player.window*`, `-1` = auto), plus the live
  title bar and borders, so a window shrunk by an earlier run is restored instead of being adopted as the
  new original. Windows that already fit are only moved; only what does not fit is shrunk, never enlarged
  beyond the original, and both sides share one factor so the aspect ratio survives. One `control -v all show_window` raise follows the layout - no always-on-top.

### Operation recording (.mmor)
- `mmor-run.ps1` (companion script, not a menu item): `-Probe` prints the instance windows and their UIA
  elements and presses nothing, `-Record` captures the normalized click points, `-Apply -File x.mmor`
  drives the Operation Recorder window. **`-Apply` is GUI automation**: it moves the cursor and sends
  mouse events to the recorder, so window position, DPI, focus and timing all affect the result.
- No `mmor-run.json` yet? The script writes a template instead of stopping: `recorderButton` is derived
  from the instance title bar's `kToolMenu.kToolMenuBtn` (the one control with a stable AutomationId),
  `playButton` stays `null` on purpose, and `-EmitConfig` refreshes that file on demand while keeping
  the pairs already captured. Only the recorder's unnamed buttons still need a `-Record` pass.
- MuMu exposes no native `.mmor` command: `MuMuManager.exe` 6.8.9.0 has no `mmor`/`script`/`play` verb
  (`control` = launch/shutdown/restart/show_window/hide_window/layout_window/app/tool/shortcut) and
  playback exists only inside the `MuMuNxMain` GUI - no pipe or endpoint accepts a recording.
- Supported alternatives, no mouse and no focus stealing: tick "Auto-execute upon starting the device"
  on the recording once, then `MuMuManager.exe control -v <n> launch` (or `restart`) - native playback,
  but one script per instance and only at boot; or inject taps through MuMu's own channel with
  `control -v <n> tool cmd -c "input tap X Y"` (replays taps, not the `.mmor`).

### Tools / ADB
- `[S]` Screenshot — `[A]` ADB command — `[AF]` ADB file transfer — `[AS]` ADB screen capture — `[AH]` ADB interactive shell
- `[O]` Clear app data — `[P]` Force stop app — `[T]` Start app
- `[E]` Export data — `[BA]` Backup instance — `[RE]` Restore — `[RB]` Rollback from backup

### Keys / certificates
- `[K]` Update GitHub token (DPAPI-encrypted, or `[E]` ephemeral session-only)
- GitFlic (gitflic.ru) token manager built into `mumu-menu.ps1` (`Show-GitFlicTokenMenu`), DPAPI-encrypted (api-token); menu `[GF]`, no companion file
- GitLab token manager built into `mumu-menu.ps1` (`Show-GitLabTokenMenu`), DPAPI-encrypted (.gitlab-tokens/tokens.dpapi, api-token); menu `[GL]`, no companion file
- Archil token manager built into `mumu-menu.ps1` (`Show-ArchilTokenMenu`), DPAPI-encrypted (.archil-tokens/tokens.dpapi, api-key/mount-token); menu `[AT]`, no companion file
- Источник обновлений (настройки mumu-ui.ps1, поле UpdateSource; по умолчанию layero — российский сайт, GitHub и CDN запасные): github / cdn / gitflic / gitlab / layero / unpkg. bootstrap-update.ps1 -Source unpkg скачивает файлы npm-пакета @mumu-manager/cli-menu через https://unpkg.com/@mumu-manager/cli-menu@latest/<файл>, проверяет полноту, .version против $scriptVer и update-bundle.sha256 при наличии; откат на GitHub; пакет @mumu-manager/cli-menu опубликован в npm. bootstrap-update.ps1 -Source layero скачивает файлы со статического сайта https://mumumanager-cli-menu.layero.app (собирается `npm run build` по layero.json в dist/), проверяет полноту, .version и update-bundle.sha256; откат на GitHub. bootstrap-update.ps1 -Source gitflic клонирует https://gitflic.ru/project/kinfe331/mumumanager-cli-menu (master), проверяет полноту, .version против $scriptVer и update-bundle.sha256 при наличии; откат на GitHub. Порядок фолбэка: выбранный источник -> cdn -> github, а для github/cdn/gitflic/gitlab последней запасной попыткой идёт Layero (деплой-окно mumu-ui.ps1, Get-UpdateFallbackChain).
- GitFlic (gitflic.ru) token manager built into `mumu-menu.ps1` (`Show-GitFlicTokenMenu`), DPAPI-encrypted (api-token); menu `[GF]`
- `[VK]` Set VirusTotal API key — `[CRT]` Create/sign certificate (auto re-sign after updates)

### Tests
- `[TC]` Connection test — `[TN]` Network test (guest probes + host-side CDN mirror freshness)
- `[TS]` Network speed test — `[TD]` Dependencies test
- `[VT]` VirusTotal scan — `[VF]` VirusTotal upload file — `[UW]` Fix Unicode / encoding (BOM repair)

### Spoofing (dual-use, own instances only)
- `[DM]` Spoof device model — `[SIM]` SIM operator / country (MCC/MNC) — `[SIM+]` View/clear auto-apply SIM config — `[PX]` Proxy / DNS per instance — `[GPU]` Switch GPU renderer (vk/dx)
- `[SC]` SIM check — `[AI]` Set Android ID — `[DI]` Random device IDs

### Info / updates / diagnostics
- `[V]` Version info — `[U]` Check for updates — `[UP]` Update plan (dry-run)
- `[F]` Verify installation (files vs release tag, signature-block aware hashing)
- `[ST]` Install status (read-only) — `[SI]` Instance status (read-only) — `[J]` Update journal — `[DIAG]` Problem diagnostics
- `[DL]` Download repository — `[CR]` Create release — `[FR]` Fix release encoding

## Workflows
### Release (auto)
- Triggers on push of a `v*` tag, or push to `main` when `mumu-menu.ps1` changes (tag derived from `$scriptVer` and created if missing)
- Builds ZIP strictly from the tag content; fails if `$scriptVer` does not match the tag version
- ZIP contains `mumu-menu.ps1`, `README.md`, `SKILL.md`, `.version` + `.sha256` sidecar
- Release body embeds the changelog; the virustotal workflow appends per-file VT verdicts

### Sync README / Sync .version
- Trigger on push to `main` when `mumu-menu.ps1` changes
- `sync-readme` regenerates the menu block in README.md; `sync-version` writes `$scriptVer` to `.version`
- Both auto-commit if changed

### Tests / lint / changelog
- `tests.yml`: Pester matrix (PS 5.1 + pwsh on pinned Pester 5.7.1, plus a preinstalled-Pester
  canary, plus a deployed-layout leg that runs the suite inside a fixture holding only the
  deployed file set - catches tests that silently need repo-only files, which would otherwise
  surface as a red run on a healthy live install) on push/PR and weekly (Monday 08:00 UTC - the
  canary tracks the runner image, which changes independently of this repo); `lint.yml`:
  actionlint; `changelog-check.yml`: gates on `relnotes.md` top section = `.version` =
  `$scriptVer` and README what's-new/table consistency
- Local replay of the full CI matrix: `tests/run-matrix.ps1` (`-Quick` skips the canary leg;
  the deployed-layout leg runs via `tests/test-deployed-layout.ps1`)

### Sanity run on a live install (repo-vs-install drift check)
- Reproduces the CI deployed-layout leg against a REAL release ZIP; expected result on both
  engines: all tests pass (0 failed) (the RepoFiles-tagged BOM test is excluded -
  an install never carries relnotes.md/RELEASE-RUNBOOK.md/update-readme.ps1). A red run on a
  healthy install means a test silently needs a repo-only file: tag it `RepoFiles`.

```powershell
# 1. Download the release ZIP + sidecar and verify the hash
$tag = 'v10.4.170'   # <- the tag to sanity-check
$dir = "$env:TEMP\menu-sanity"; New-Item -ItemType Directory -Path $dir -Force | Out-Null
curl.exe -sL -o "$dir\release.zip" "https://github.com/genrihx2/MuMuManager-CLI-Menu/releases/download/$tag/MuMuManager-CLI-Menu-$tag.zip"
curl.exe -sL -o "$dir\release.zip.sha256" "https://github.com/genrihx2/MuMuManager-CLI-Menu/releases/download/$tag/MuMuManager-CLI-Menu-$tag.zip.sha256"
$expect = (Get-Content "$dir\release.zip.sha256").Split(' ')[0]
$actual = (Get-FileHash "$dir\release.zip" -Algorithm SHA256).Hash.ToLower()
if ($actual -ne $expect) { throw "SHA mismatch: $actual" }

# 2. Unpack = a genuine deployed layout (exactly 8 files, no repo-only docs)
Expand-Archive -LiteralPath "$dir\release.zip" -DestinationPath "$dir\install" -Force

# 3. Drop in ONLY the suite + runner (same as the CI fixture; nothing else from tests/)
Copy-Item tests\run-pester.ps1, tests\mumu-menu.Tests.ps1 "$dir\install\tests\"

# 4. Run the suite on both engines against the same install copy
$pester = "$env:TEMP\pester-5.7.1"   # private pinned copy (see tests/run-pester.ps1)
pushd "$dir\install"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File tests\run-pester.ps1 -PesterVersion 5.7.1 -ModuleDir $pester -ExcludeTag RepoFiles
pwsh.exe        -NoProfile -ExecutionPolicy Bypass -File tests\run-pester.ps1 -PesterVersion 5.7.1 -ModuleDir $pester -ExcludeTag RepoFiles
popd
```

- CI equivalent: `tests/test-deployed-layout.ps1` (builds the fixture itself; used by the
  `pester-unit (deployed layout / both engines)` job)

### Security scan
- PSScriptAnalyzer with custom settings, SARIF output for GitHub code scanning

### Release guard (weekly)
- Audits every release newer than v1.18.6: canonical asset set (ZIP + .sha256), VT verdicts
  in the body, and repo `.version` == latest release tag; opens an issue on drift

### CDN sync
- Purges the jsDelivr `@main` mirror cache on every push to main (5 files), weekly
  self-heal, and manual dispatch — the update transport itself is SHA-pinned and immune

## Versioning
- The version is stored in `$scriptVer` in `mumu-menu.ps1`. The menu header prints it: this is the version of the code that is running.
- `.version` is the install marker. The menu reads it to know which version is installed, and writes it back when it differs from `$scriptVer`. The marker is not the version to report; use the header value.
- CI syncs `.version` from `$scriptVer`; keep both and the relnotes top section equal
- To create a release: bump `$scriptVer` + `.version` + `package.json` (+ the `package-lock.json` root version) + changelog entries, commit, push
- Tags follow `vX.Y.Z`; installations verify themselves against the tag via `[F]`

## Security
- Device spoofing is DUAL-USE: privacy/testing on YOUR OWN instances only
- GitHub token stored DPAPI-encrypted (`.github-token.dpapi`) or session-only (`[K]` -> `[E]`, never written to disk)
- Update transport: api.github.com contents API pinned to the exact commit SHA; one fallback
  fetch through the cdn.jsdelivr.net mirror of the same pinned commit; every file hash-verified
- Code signing via self-signed certificate (`[CRT]`); bootstrap re-signs `mumu-menu.ps1` after each update
- Browser SmartScreen warnings on `.ps1` downloads are extension triggers; unblock MOTW via
  `Unblock-File` or file Properties (see README SmartScreen section)
- See SECURITY.md for the full policy, endpoint table, threat model and false-positive appeal guide

## Troubleshooting
- MuMu not found: edit `$MumuPath` at top of `mumu-menu.ps1`
- Version mismatch: run `[V]`; installation integrity: run `[F]`
- Update fails (rate limit): run `[K]` to set a GitHub token; history: `[J]`
- Something broke after an update: `[RB]` rollback, or re-run `bootstrap-update.ps1`
- Health overview: `[DIAG]` (stale journal fails are classified as historical info)
- Certificate expired: run `[CRT]` -> `[1]` to recreate
