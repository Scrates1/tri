# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [1.3.1] - 2026-12-03

### Added
- **Relative subdirectory graduation**: `tri graduate`/`tri grad` and inline `Ctrl-G` support relative subdirectories under the graduate root (for example, `tri grad api-v2 work/api-v2`).
- **Extra inline editing shortcuts**: `Ctrl-Backspace` (segment-aware backward delete) and `Ctrl-Left` / `Ctrl-Right` (word/segment cursor navigation) in the TUI and browser playground, plus `PageUp`/`PageDown` navigation in the browser simulator.

### Changed
- **Aligned empty-state prompts and semantic status colors** across the TUI, documentation, and browser playground (green = success, yellow = warnings/deletes, red = errors).
- **Updated English & Chinese READMEs** with sequential, copy-paste-ready `Your First Session` examples, accurate `*-TriProject` cmdlet examples using exact directory names (`$p.Name` / `$r.Name`), relative subdirectory graduation, and an explicit Windows PowerShell 5.1 `MAX_PATH` vs. PowerShell 7 long-path note.

### Fixed
- **Exact `.NET` `OrdinalIgnoreCase` tie-breaking in `docs/ranker.js`**: uppercased UTF-16 code unit comparison so `'a'` (`0x41`) sorts before `'_'` (`0x5F`) on tied score and timestamp, matching `TriV2.Engine.Rank`.
- **Browser playground `Ctrl-G` live preview**: now resolves full paths (`D:\my-app`), tilde paths (`~/my-app`), and relative subdirectories via `resolveSimulatorGraduateDest` instead of flattening them under `GRAD_ROOT`.
- **Browser playground `confirmDelete` safety & toast tone**: pressing `Enter` or clicking the bottom `Enter` keycap during delete confirmation now safely cancels (matching `Picker.cs` where only `y`/`Y` confirms), and delete completion uses yellow (`warn`) toast styling.
- **Browser shell simulator validation & parity**: `tri new` and `tri .` now enforce `validateSimulatorName` (rejecting reserved names like `CON`, `.tri.json`, and >120-char slugs) and report `Already exists` instead of silently entering; `tri cd` opens the picker with `allowCreate = false` (`[cd]` badge, `+ Create` hidden); `computeRenameName` adds today's date prefix for undated directories; and `resolveSingleProject` normalizes whitespace before exact matching.
- **Browser playground interaction polish**: clicking a row during auto-demo stops auto-demo and immediately handles the click instead of swallowing it, and `Up`/`Down`/`Ctrl-J`/`Ctrl-K` clamp at list bounds without wrapping.

## [1.3.0] - 2026-12-02

### Added
- **Unambiguous slug/fuzzy CLI resolution** across `tri delete`/`rm`, `tri rename`/`mv`, and `tri graduate`/`grad` (matching full name, unique date-stripped slug, or unique fuzzy match so `tri grad api-bench` and `tri mv api-bench v2` work without typing `YYYY-MM-DD-`).
- **Native PowerShell Tab completion** via `Register-ArgumentCompleter` for `tri` subcommands and existing experiment directories.
- **Safe CLI deletion confirmation** on `tri delete`/`tri rm`: interactive `[y/N]` prompt, `-Force` to bypass (and required in non-interactive scripts), and explicit `Deleted <path>` output.
- **Unquoted multi-word names** across `rename`, `graduate`, `clone`, `worktree`, and `.`.
- **Collision-safe GitHub PR directory naming**: GitHub PR URLs now default to `YYYY-MM-DD-<owner>-<repo>-pr-<id>` to prevent same-day multi-PR collisions.
- **TUI polish**: segment-aware `Ctrl-W` deletion (stopping on `-`, `_`, `\`, `/`, and spaces), `Ctrl-R` slug pre-fill with live `-> YYYY-MM-DD-<slug>` preview, preserved selection and scroll position across inline actions, friendly empty-state onboarding prompt, `[wt]` Git worktree badge, and semantic green/red/yellow status bar.
- **Extracted `docs/ranker.js` module** (UMD / CommonJS dual-compatible) powering the browser playground with golden-vector parity against `TriV2.Engine.Rank`.
- Expanded browser playground shell simulator with `tri root`, `tri .`, `tri delete`/`rm` (with `[y/N]` prompt and `-Force`), `tri rename`/`mv`, and `tri graduate`/`grad`.

### Changed
- **Modular C# engine (`Tri/Engine/*.cs`, namespace `TriV2`)**: split monolithic `Tri/Engine.cs` into six focused source files (`Models.cs`, `FileSystem.cs`, `FuzzyRanker.cs`, `ProjectValidator.cs`, `AnsiRenderer.cs`, `Picker.cs`) with single-source `ProjectValidator` validation and fast single-scan `FindStaleVisitKeys` pruning.
- Dynamic runtime `TODAY_PREFIX`, C#-parity `+ Create` suppression, and `'now'` age formatting in the interactive web playground.
- Updated English & Chinese READMEs with Windows PowerShell 5.1 `ExecutionPolicy Bypass` fallback, upgrade instructions, optional `Set-Alias t tri` tip, and `--` parameter-order notes.

## [1.2.0] - 2026-12-01

### Added
- Grapheme-aware inline cursor editing (`LineBuffer`) in the interactive TUI search, rename, and graduate prompts, with full cursor movement and Unicode cluster handling.
- Vim-style list navigation (`Ctrl-J` / `Ctrl-K`) alongside arrow keys in the interactive picker.
- Multi-mark batch deletion (`Ctrl-D`) allowing multiple experiment directories to be marked and deleted together with confirmation.
- Project graduation workflow via `Ctrl-G`, `tri graduate`, and `Move-TriProject` to promote experiments out of `TRI_PATH` into permanent locations.
- Project migration workflow via `tri migrate` and `Import-TriProject` to import existing directories into `TRI_PATH` with date-prefix handling.
- `tri .` non-Git fallback so directories outside a Git repository can still be handled cleanly.
- Full Git linked worktree lifecycle management: automatic worktree pruning on delete and bidirectional `.git` link preservation on rename, graduate, and migrate.
- Cross-volume `MoveDirectorySafe` helper in C# `Engine` for safe directory moves across drives/volumes.
- Hidden-directory support across listing, entering, renaming, graduating, migrating, and deleting experiments.
- Expanded dual-shell automated test suite to 43 tests covering Windows PowerShell 5.1 and PowerShell 7.

## 1.1.0 - 2026-11-30

### Added
- Runtime-tagged precompiled DLL caching (`netcore<major>` / `netfx<major>`) to eliminate repeated `Add-Type` startup overhead across PowerShell 7 and Windows PowerShell 5.1.
- Native C# `LoadItems` directory loader for fast workspace enumeration.
- Optimal dynamic-programming fuzzy scoring with `MatchedIndices` character-level highlighting in the interactive TUI.
- Interactive `Ctrl-R` inline rename and `Ctrl-D` delete actions.
- `Engine.DeleteDirectorySafe` with nested junction and reparse-point protection to prevent following symlinks/junctions during deletion.

### Fixed
- AltGr international keyboard input handling and small-terminal rendering resilience.
- GitHub PR URL subpath parsing and subdirectory worktree creation edge cases.

## 1.0.0 - 2026-11-26

### Added
- Initial native Windows PowerShell 5.1 and PowerShell 7 implementation inspired by `tobi/try`.
- Core `tri` CLI and exported functions (`Get-TriProject`, `New-TriProject`, `Enter-TriProject`, `Remove-TriProject`, `Rename-TriProject`) with interactive TUI picker, Git clone/worktree support, and zero-config module installation via `install.ps1`.

[1.3.1]: https://github.com/Scrates1/tri/releases/tag/v1.3.1
[1.3.0]: https://github.com/Scrates1/tri/releases/tag/v1.3.0
[1.2.0]: https://github.com/Scrates1/tri/releases/tag/v1.2.0
