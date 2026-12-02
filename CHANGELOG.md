# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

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

[1.3.0]: https://github.com/Scrates1/tri/releases/tag/v1.3.0
[1.2.0]: https://github.com/Scrates1/tri/releases/tag/v1.2.0
