# ZK-Custom — Technical Architecture & AI Session Context

> **Purpose:** Single source of truth for future developers and AI coding sessions working on `d:\ZiCk\Proyectos\Zk-Custom`. Read this document before making any architectural or code changes.

---

## 1. Non-Negotiable Engineering Rules

1. **Zero System Damage & Zero External Executables:**
   - NEVER modify `System32`, install `.msstyles` patchers (`SecureUxTheme`, `UltraUXThemePatcher`, `StartAllBack`), or execute/retain `.exe`, `.dll`, or `.msstyles` files from external downloads.
   - All visual changes MUST go strictly through **Windhawk** (`windhawk-cli`), **Lively Wallpaper**, **HKCU** registry keys (backed up to `backups\<timestamp>\`), or clean Win32 resource DLLs compiled locally from `.ico` files via Windows' own `csc.exe`.
2. **UTF-8 with BOM on PowerShell 5.1 Scripts:**
   - PowerShell 5.1 reads `.ps1` / `.psm1` files without BOM as Windows-1252 (ANSI), corrupting Spanish accents (`á, é, í, ó, ú, ñ, «, »`).
   - **Every modified `.ps1` and `.psm1` file MUST be saved as UTF-8 with BOM (`0xEF 0xBB 0xBF`).**
   - JSON files MUST be saved as UTF-8 without BOM (`New-Object Text.UTF8Encoding($false)`).
3. **Zero WPF UI Thread Blocking:**
   - Network requests, `msedge.exe --headless --dump-dom`, archive extraction (`tar.exe`), catalog rebuilds, and AI theme generation MUST run in background `Runspace` / `RunspacePool` jobs monitored by `DispatcherTimer`, never synchronously on the WPF UI thread.
4. **Strict Security Whitelist for Archive Extraction:**
   - `Expand-ZKSafeArchive` (`modules\CatalogExpanderAgent.psm1`) extracts using `tar.exe`, keeps ONLY `.png`, `.bmp`, `.cur`, `.ani`, `.inf`, `.ico`, `.jpg`, `.mp4`, `.webm`, `.wav`, and immediately deletes the source archive plus any `.exe`, `.dll`, or `.msstyles`.
5. **Frozen Subsystem — Wireless Battery Monitor:**
   - `tools\battery\ZK-BatteryBar.cs`, `tools\battery\ZK-BatteryBar.exe`, `tools\battery\Build-BatteryBar.ps1`, `modules\38-BatteryMonitor.ps1`, and `catalog\static\battery.json` are production-verified and frozen. Do not modify unless explicitly requested.

---

## 2. Repository Map & Module Responsibilities

### Root Entry Points
| File | Role |
| :--- | :--- |
| `ZK-Custom.exe` / `Wizard.cmd` | Launches `Wizard.ps1` with `-STA` and elevation. |
| `Wizard.ps1` | Main WPF application (~4,800 lines): 29 sections, live desktop preview (`Render-Desktop`), family grouping, interactive Clock Builder, 2-tab Start Menu, Sound Board, Deep Clean UI, async agents, and `-SelfTest` (9 automated suites). |
| `Install.cmd` / `Install.ps1` | Headless applier reading `config.json`, running `Compat.psm1`, backing up state, executing enabled modules in numeric order (`10-*` to `75-*`), managing single `Restart-Explorer` + Lively relaunch, and registering UpdateGuard. Supports `-DryRun`. |
| `Restore.ps1` | Full rollback from `backups\<timestamp>\`: stops `explorer.exe` cleanly BEFORE `Restore-Windhawk` (prevents `0xc0000005` crash), restores HKCU `.reg`, removes created files/tasks/UpdateGuard, restarts Explorer. |
| `config.json` | Active user state & selections. Auto-regenerated cleanly by `Wizard.ps1` if missing (e.g., after factory reset). |

### Core Modules (`modules\`)
| Module | Exports / Purpose |
| :--- | :--- |
| `Core.psm1` | `Initialize-ZKCustom`, `Set-RegValue`, `Backup-RegistryKey`, `Read-CursorInf`, `Restart-Explorer`, `Test-ZKCatalogItemValid` (strict Phase 0 catalog validator: rejects broken/uncompiled/mismatched Windhawk items). |
| `Compat.psm1` | `Get-ZKSystemProfile` (auto low-resource detection), `Repair-ZKConfig` (in-memory safety fixer: 3-line clock `TaskbarHeight >= 48`, strips undeclared `controlStyles*` from `taskbar-clock-customization`, browser contrast rules preserving glass while disabling `ThemeBackground`/`AccentColorControls` on `opera.exe`/`chrome.exe`/`msedge.exe`/`brave.exe`/`vivaldi.exe`/`firefox.exe`, translucent battery pill, Start Menu/Explorer PNG dark scrim, LowResources cleanup), `Get-ZKTranslucentSettings`, `Get-ZKGlassRules`. |
| `Windhawk.psm1` | `Install-Windhawk`, `Set-WindhawkMod`, `Backup-Windhawk`, `Restore-Windhawk`, `Hide-Windhawk`, `Restart-ShellHosts`. |
| `CatalogExpanderAgent.psm1` | `Expand-ZKSafeArchive`, `Invoke-ZKVSThemesCrawl` (Edge headless + 24h cache in `cache\vsthemes\`, hybrid pages `1–8` into `catalog\generated\vsthemes-index.json` across 7 categories), `Ensure-ZKVSThemeItemReady` (on-demand hydration + conversion), `Get-ZKVSThemesIndexItems`, `Test-ZKVSThemesAutoSyncNeeded`, `Start-ZKCatalogSyncJob` / `Test-*` / `Get-*`, `Import-ZKVSThemesSoundPack`, `Import-ZKWindhawkGuideThemes`. |
| `SearchAgents.psm1` | `Resolve-SearchIntent`, `Start-ZKSmartSearch`, `Start-ZKSectionWebSearch`, `Get-ZKSectionSearchCapabilities`. **DeviantArt is permanently disconnected**; allowed web sources are Wallhaven, GitHub, and VSThemes. |
| `ThemeComposerAgent.psm1` | `Invoke-ZKComposeThemeCore`, `Start-ZKThemeComposerJob`, `Start-ZKThemeBatchJob`, `ConvertFrom-ZKVSThemeToWindhawk` (translates `vsthemes.org/en/themes/windows11/` entries into 100% native Windhawk themes), `Get-ZKContrastRatio` (WCAG >= 4.5:1), `Get-ZKImageDominantColors`. Never modifies `catalog\static\themes.json`. |
| `OrbArt.ps1` | Vector orb renderer (`New-OrbImage`, `Save-OrbSet`, `New-FolderImage`, `Save-IcoFile`) + `Build-ZKVectorOrbsHD` (generates 16 curated HD transparent orbs at `64x64` & `128x128` into `catalog\previews\orbs\`, `assets\orbs\hd\`, `catalog\static\startbtn.json`). |
| `OrbPremium.ps1` | `Test-ZKOrbImageValid` (`1:1` ±10% with ≥12% alpha OR `1:3` vertical strip; rejects panoramic screenshots), `Convert-ZKOrbBmpToPng` (`#FF00FF` magenta / `#000000` black -> transparent alpha), `Import-ZKOrbPacksFromFolder` (auto-scans `assets\orbs\packs\`), `Import-ZKVSThemesOrbPack` (`MulticolorFamily` vs `MegaPack`), `Invoke-ZKPurgeGenericOrbs`, `Invoke-ZKPurgeDeviantArtOrbs`. |
| `IconTools.ps1` | Native Win32 icon/cursor extraction (`Get-IconBitmap`, `Test-IconResource`, `Get-CursorBitmap`) + `Build-ZKIconPackDll` (compiles clean Win32 resource `.dll` via `csc.exe` + `BeginUpdateResource`/`UpdateResource` mapping standard shell icon IDs `3, 4, 8, 15, 31, 32, 109, 184, 113`). |
| `10-Theme.ps1` .. `75-DayNight.ps1` | Ordered apply modules. Key highlights:<br>- `22-Sounds.ps1`: `ConvertTo-ZKNormalizedWav` (PCM 44.1 kHz / 16-bit at 90% peak), `Get-ZKSoundSchemeMap` (7 events), writes both `.Current` and active scheme subkey in `HKCU:\AppEvents\Schemes`.<br>- `30-Windhawk.ps1`: `Resolve-ZKModPaletteTokens` resolves `{primary}`, `{secondary}`, `{highlight}`, `{text}`, `{base}` before calling `Set-WindhawkMod`.<br>- `40-Cursors.ps1`: `New-ZKAutoCursorInf` auto-generates `zk-auto.inf` (15 standard roles) when a pack lacks `.inf`; supports `localDir`.<br>- `62-Animated.ps1`: Lively Wallpaper HTML templates + `.mp4`/`.webm` video support. |
| `90-DeepClean.ps1` | `Get-ZKDeepCleanReport` (real-time MB/count across Cache, UnusedThemes, UnusedImports, Backups), `Invoke-ZKDeepClean` (`-DryRun` supported), `Invoke-ZKFactoryReset` (runs `Restore.ps1` if backups exist, recreates clean `config.json`, preserves `catalog\static\themes.json`, rebuilds index, relaunches `Wizard.ps1`). |

### Catalog & Tools
- `catalog\Build-Catalog.ps1`: Generates Windhawk/wallpaper catalogs (`-IndexOnly` rebuilds `search-index.json`, HD vector orbs, local orb packs, and purges DeviantArt offline).
- `catalog\Build-FontPreviews.ps1`: Loads `.ttf`/`.otf` into memory via `System.Drawing.Text.PrivateFontCollection.AddFontFile()` and renders uniform terminal cards (`catalog\previews\fonts\v3\*.png`) with real text + Nerd Font glyphs (`\uF121`, `\uF303`, `\uF07C`, `\uF418`, `\uF013`). Supports `-Offline`.
- `tools\Watch-WindowsUpdate.ps1`: UpdateGuard (`-Simulate`, `-Register`, `-Unregister`).
- `tools\Switch-DayNight.ps1`: Scheduled Day/Night palette switcher.

---

## 3. Critical Platform & PowerShell 5.1 Gotchas (Learned from Real Bugs)

1. **`OrderedDictionary` Integer Key Trap:**
   - Never use `[int]` keys on `[ordered]@{}` (`System.Collections.Specialized.OrderedDictionary`)! Indexing `$od[3]` performs a **positional lookup** (throws `ArgumentOutOfRangeException` or `ArgumentException`). Always prefix or stringify keys (`"k_$key"`, `"3"`).
2. **`ConvertFrom-Json` Array Wrapping:**
   - `@(Get-Content file.json -Raw | ConvertFrom-Json)` can wrap a PS 5.1 array inside a 1-element array, and `ConvertTo-Json $arr` can emit `{"value": [...]}`. Always unwrap `$arr = if ($raw -is [Array]) { $raw } else { @($raw) }` and serialize with `ConvertTo-Json -InputObject $arr -Depth 8`.
3. **Dot-Sourcing Scripts with `param($Config, $Root)`:**
   - Dot-sourcing `. .\modules\22-Sounds.ps1` without arguments binds `$Root = $null` in the caller's scope! Always pass `-Config $null -Root $Root` when dot-sourcing installer modules from `Wizard.ps1` or agents.
4. **Windhawk `taskbar-clock-customization` Declared Settings:**
   - NEVER emit `controlStyles*` or `resourceVariables*` on `taskbar-clock-customization` (those belong to `windows-11-taskbar-styler`).
   - On Windows 11, `MiddleLine` is Windows 10 ONLY. Real 3-line clocks on Windows 11 use `%newline%` inside `BottomLine` + `TimeStyle.LineHeight = 11`, `DateStyle.LineHeight = 11`, `TextSpacing = -2`, and `DataCollection.UpdateInterval` in **seconds** (`1` or `2`, not `1000`).
5. **WPF Color Conversion & File Locks:**
   - Always use `ConvertTo-ZKSafeColor` / `ConvertTo-ZKSafeBrush` in `Wizard.ps1` (never raw `[Windows.Media.ColorConverter]::ConvertFromString` on untrusted strings).
   - Format XAML decimal opacities with `[Globalization.CultureInfo]::InvariantCulture` (Spanish Windows formats floats with commas).
   - Expand `%APPDATA%` with `[Environment]::ExpandEnvironmentVariables(...)` before inserting into XAML `ImageBrush`.
   - When regenerating PNG previews while `ZK-Custom` may be open, write via `MemoryStream` -> `[IO.File]::WriteAllBytes` (and versioned folders like `previews\fonts\v3\` if previous files are locked by WPF).
6. **Headless `Compress-Archive` Console Bug:**
   - In non-interactive/redirected shells, `Compress-Archive` can throw Win32 `0x5` (`Write-Progress`). Prefer `[System.IO.Compression.ZipFile]::CreateFromDirectory(...)`.
7. **Wizard UI Theme & Family Grouping:**
   - `Update-UiTheme` ALWAYS calls `Set-UiTheme (Get-WindowsPalette)` so the ZK-Custom UI matches the live Windows dark/light mode and accent color on every run.
   - `$GroupedFamilySteps` (`explorer`, `notifications`, `taskbar`, `startmenu`, `effects`, `borders`, `icons`, `cursors`, `lockclock`, `startbtn`) collapses multi-variant families into 1 card (`N variantes` badge) with variant pills + `syncPalette = $true` in *Ajustes*.
   - `Render-Desktop` displays the real high-res preview IN PLACE for both hovered AND selected items (plus styled Explorer title buttons and PNG watermarks).

---

## 4. Verification Contract (Must Pass Before Any Commit)

Run both commands and require **`ExitCode: 0`**:

```powershell
powershell -NoProfile -STA -ExecutionPolicy Bypass -File .\Wizard.ps1 -SelfTest
.\Install.cmd -DryRun
```

### Current 9 Automated SelfTest Suites in `Wizard.ps1 -SelfTest`
- **TEST 1:** `Compat.psm1` (battery pill on transparent taskbar, Start Menu PNG dark scrim, LowResources rules).
- **TEST 2:** `SearchAgents.psm1` (intent resolution, global & per-section RunspacePool search).
- **TEST 3:** `ThemeComposerAgent.psm1` (additive custom themes, WCAG contrast >= 4.5:1, `themes.json` SHA-256 unchanged, session autosave).
- **TEST 4:** Expanded catalogs (32 palettes, 22+ themes, responsive layout, LowResources toggle).
- **TEST 5:** Phase 0–4 strict audit (0 duplicates, 0 invalid items, Explorer PNG scrim, `agent-sources.json`, 8 archetypes, 3 Lively templates, `22-Sounds.ps1`, `Watch-WindowsUpdate.ps1 -Simulate`).
- **TEST 6:** Async catalog sync + `Expand-ZKSafeArchive` whitelist, Orbs `1:1`/`1:3` + BMP magenta conversion, 3-line Clock (`%newline%`, no `controlStyles*`, `Compat.psm1` 48px), 2-tab Start Menu, family grouping + `syncPalette`.
- **TEST 7:** 0 DeviantArt entries in `startbtn`, 16 HD Vector Orbs, `ConvertTo-ZKSafeBrush` resilience, `90-DeepClean.ps1 -DryRun` + factory reset preserving `themes.json`.
- **TEST 8:** `PrivateFontCollection` font previews, global family counts across all 10 grouped sections, 14 lockclock styles, dynamic clock palette modes (`desktop`/`app`/`custom`), WAV 90% normalization + `Import-ZKVSThemesSoundPack`.
- **TEST 9:** VSThemes full integrator (`Build-ZKIconPackDll` via `csc.exe` + Win32 `Test-IconResource`, `New-ZKAutoCursorInf` + `Read-CursorInf`, `Import-ZKVSThemesOrbPack` `MulticolorFamily` vs `MegaPack`, `ConvertFrom-ZKVSThemeToWindhawk`).
