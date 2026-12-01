# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [1.2.0] - 2026-12-01

### Added
- Grapheme-aware inline cursor editing (`LineBuffer`) in the interactive TUI search, rename, and graduate prompts, with full cursor movement and Unicode cluster handling.
- Vim-style list navigation (`Ctrl-J` / `Ctrl-K`) alongside arrow keys in the interactive picker.
- Multi-mark batch deletion (`Ctrl-D`) allowing multiple experiment directories to be marked and deleted together with confirmation.
- Project graduation workflow via `Ctrl-G`, `tri graduate`, and `Move-TryProject` to promote experiments out of `TRY_PATH` into permanent locations.
- Project migration workflow via `tri migrate` and `Import-TryProject` to import existing directories into `TRY_PATH` with date-prefix handling.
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
- Core `tri` CLI and exported functions (`Get-TryProject`, `New-TryProject`, `Enter-TryProject`, `Remove-TryProject`, `Rename-TryProject`) with interactive TUI picker, Git clone/worktree support, and zero-config module installation via `install.ps1`.

[1.2.0]: https://github.com/Scrates1/try-windows/releases/tag/v1.2.0
