<div align="center">

# `tri`

**A humble Windows & PowerShell implementation inspired by [`tobi/try`](https://github.com/tobi/try) — fresh experiment directories for every idea.**

[![CI](https://github.com/Scrates1/tri/actions/workflows/ci.yml/badge.svg)](https://github.com/Scrates1/tri/actions/workflows/ci.yml)
[![Live Demo](https://img.shields.io/badge/Live_Demo-Try_in_Browser-00c8b3?style=flat)](https://scrates1.github.io/tri/)
[![PowerShell](https://img.shields.io/badge/PowerShell-5.1%20%7C%207%2B-2563eb)](#30-second-quick-start)
[![Platform](https://img.shields.io/badge/Platform-Windows%2010%20%2F%2011-0ea5e9)](#why-i-built-this)
[![Dependencies](https://img.shields.io/badge/Dependencies-Zero-10b981)](#architecture-performance--safety)
[![License: MIT](https://img.shields.io/badge/License-MIT-f59e0b)](LICENSE)

**English** · **[简体中文](README.zh-CN.md)** · **[Live Interactive Demo ↗](https://scrates1.github.io/tri/)** · **[Changelog](CHANGELOG.md)**

<br />

<a href="https://scrates1.github.io/tri/"><img src="assets/tui-preview.svg" alt="tri interactive fuzzy picker running in Windows PowerShell" width="840" /></a>

</div>

---

## Why I Built This

Huge thanks to **Tobias Lütke ([@tobi](https://github.com/tobi))** for creating [`tobi/try`](https://github.com/tobi/try) and sharing it under the MIT license! I immediately fell in love with its philosophy — giving every quick prototype, 3 AM idea, or PR review a clean, date-prefixed home (`YYYY-MM-DD-name`) and jumping back into it effortlessly.

Because my day-to-day workflow lives on **Windows and PowerShell**, I really wanted to use `try` natively without setting up Ruby or switching into WSL just to manage local folders. So I built this Windows/PowerShell edition following the spirit and UX of the original project. Since PowerShell reserves `try` as a language keyword (`try { } catch { }`), the command is named **`tri`**.

### Comparison with `tobi/try` & Our Own Little Touches

`tri` is not a line-by-line clone — while staying faithful to the spirit of [`tobi/try`](https://github.com/tobi/try), we made a few deliberate adaptations and small quality-of-life touches for Windows and PowerShell workflows:

| Dimension | Upstream `tobi/try` | `tri` (Windows / PowerShell Edition) |
| --- | --- | --- |
| **Target environment** | macOS / Linux native (Ruby / Spinel), minimal & portable | Windows 10/11 (PowerShell 5.1 & 7+), zero Ruby / WSL / .NET SDK needed |
| **Command name** | `try` | `tri` *(avoids PowerShell's reserved `try` keyword)* |
| **Shell integration** | Portable POSIX `eval "$(try init)"` hook | Auto-discovered via `PSModulePath` with in-process `Set-Location -LiteralPath` — never touches `$PROFILE` or `PATH` |
| **Startup model** | Fast Ruby / native CLI invocation | Runtime-tagged precompiled C# DLLs (**117–184 ms** cold start, **~0 ms** subsequent calls in the same terminal) |
| **Recency tracking** | Uses directory `mtime` (zero extra metadata files) | Dedicated `.try-windows.json` (locked atomic writes + stale-entry pruning) so project directory timestamps stay untouched |
| **Fuzzy ranking** | Lightweight subsequence & recency scoring (our direct inspiration) | Non-greedy DP optimal alignment so searching a suffix inside a long folder name isn't hijacked by earlier scattered letters (**13–17 ms** for 5,000 dirs) |
| **Input & Unicode** | Standard POSIX terminal UX | East Asian wide-char (CJK / Emoji) alignment, grapheme-aware inline cursor editing (`←/→`, `Home/End`, `Delete`), and Windows `AltGr` support |
| **Windows & Git safety** | POSIX filesystem conventions | Iterative nested-junction/reparse-point safe delete, cross-volume `MoveDirectorySafe`, plus automatic `git worktree prune` on delete & link repair on rename/graduate/migrate |
| **Scope & extras** | Supports terminal multiplexer tab renaming, etc. | Multiplexer tab renaming is not ported; adds native PowerShell object pipelines (`tri list`) and strict `-NonInteractive` scripting |

> **Credit & scope note:** All credit for the original concept, UX, and fuzzy-scoring idea goes to [`tobi/try`](https://github.com/tobi/try). `tri` is an independent community Windows/PowerShell port, not an official upstream release.

---

## 30-Second Quick Start

### Install

Clone the repository and run `.\install.ps1` from PowerShell:

```powershell
git clone https://github.com/Scrates1/tri.git
cd tri
.\install.ps1
tri help
```

What `install.ps1` does (and does **not** do):
- Copies `TryWindows` (`1.2.0`) to your user module folders (`Documents\PowerShell\Modules\TryWindows\1.2.0` and `Documents\WindowsPowerShell\Modules\TryWindows\1.2.0`).
- Automatically precompiles runtime-specific engine DLLs for both PowerShell 7 (`pwsh`) and Windows PowerShell 5.1 (`powershell`) when present on your machine.
- Makes **zero** edits to `$PROFILE`, `PATH`, `ExecutionPolicy`, or Git config, and requires **no administrator privileges**. New PowerShell windows auto-discover `tri`.

<details>
<summary>Try it without installing (ad-hoc module load)</summary>

```powershell
Import-Module .\TryWindows\TryWindows.psd1
```

On first use, `tri` automatically compiles and caches its DLL in `%LOCALAPPDATA%\TryWindows\cache` (falling back to in-memory compilation if the cache folder is read-only).

</details>

### Your First Session

```powershell
tri new api gateway bench     # Creates C:\Users\you\src\tries\2026-12-01-api-gateway-bench & cds into it
tri                           # Opens the interactive fuzzy picker
tri api                       # Opens the picker pre-filtered with "api"
tri .                         # Inside a Git repo: detached worktree; outside Git: dated scratch directory
tri graduate 2026-12-01-api-gateway-bench   # Promotes experiment to your permanent projects folder & enters it
```

---

## Interactive Lifecycle

Everything happens in one tight terminal loop — rename, graduate, or batch-delete projects without ever leaving the picker:

```mermaid
flowchart LR
    Start["tri or tri query"] --> Picker["Fuzzy Picker TUI"]
    Picker -->|"Enter on match"| Open["Enter directory and record visit"]
    Picker -->|"Enter on + Create"| Create["Create YYYY-MM-DD-name and enter"]
    Picker -->|"Ctrl-R"| Rename["Inline Rename"]
    Picker -->|"Ctrl-G"| Graduate["Inline Graduate Move"]
    Picker -->|"Ctrl-D + Enter + y"| Delete["Multi-Mark Safe Delete"]
    Rename -->|"Reload list + status"| Picker
    Graduate -->|"Reload list + status"| Picker
    Delete -->|"Prune worktrees + reload"| Picker
    Picker -->|"Esc / Ctrl-C"| Cancel["Exit without changing CWD"]
```

---

## Interactive Keybindings

Interactive selection runs in any standard Windows terminal (Windows Terminal, ConHost, VS Code integrated terminal). For PowerShell ISE, redirected streams, or automation scripts, use [non-interactive commands](#powershell-automation--scripting).

| Category | Keybinding | Action |
| --- | --- | --- |
| **Navigation** | `↑` / `↓`, `Ctrl-P` / `Ctrl-N`, `Ctrl-K` / `Ctrl-J` | Move selection up / down |
| | `PageUp` / `PageDown` | Jump one page up / down |
| **Inline Editing** *(Query, Rename & Graduate)* | `←` / `→` | Move cursor left / right across graphemes |
| | `Home` / `Ctrl-A` · `End` / `Ctrl-E` | Jump to start / end of input |
| | `Backspace` / `Delete` | Delete character before / at cursor |
| | `Ctrl-W` | Delete word backward |
| | `Ctrl-U` | Clear entire input line |
| **Actions** | `Enter` | Open selected project, run `+ Create`, or open delete confirmation (`y` to confirm) when items are marked |
| | `Ctrl-R` | Rename selected project inline *(preserves `YYYY-MM-DD-` prefix unless changed)* |
| | `Ctrl-G` | Graduate selected project inline *(defaults to slug; accepts relative name or full/`~` path; refreshes picker in place without changing CWD, whereas CLI `tri graduate` enters the graduated directory)* |
| | `Ctrl-D` | Toggle `[x]` delete mark *(advances selection when marking, stays put when unmarking)* for rapid batch selection |
| | `Esc` | Cancel sub-prompt → clear delete marks → exit picker without changing directory |
| | `Ctrl-C` | Cancel current prompt or exit picker immediately |

---

## Command Reference & Git Workflows

### Core Commands

| Command | Alias | Description |
| --- | --- | --- |
| `tri` | — | Open interactive fuzzy picker |
| `tri <query>` | — | Open picker pre-filled with `<query>` |
| `tri new <name>` | — | Create `YYYY-MM-DD-<name>` *(spaces become `-`)* and enter it |
| `tri cd [query]` | — | Pick from existing projects only *(hides `+ Create`)* |
| `tri cd <name> -NonInteractive` | — | Unambiguous jump for scripts *(throws on 0 or >1 matches)* |
| `tri list [query]` | — | Output ranked `[pscustomobject]` items for PowerShell pipelines |
| `tri rename <old> <new>` | `tri mv` | Rename project, preserve date prefix, handle case-only renames & Git worktrees |
| `tri delete <name>` | `tri rm` | Safely delete project directory and auto-prune Git worktrees |
| `tri graduate <name> [target]` | `tri grad` | Move project to graduate root *(or full path)*, stripping date prefix by default, and enter it |
| `tri migrate <dir> [name]` | — | Move an external directory into tries using its `LastWriteTime` date and enter it |
| `tri root` | — | Print the resolved tries root directory |
| `tri help` | `--help`, `-h` | Show built-in usage reference |
| `tri version` | `--version` | Print installed version (`tri 1.2.0`) |

> **Names starting with `-` or matching a subcommand:** PowerShell strips an unquoted `--` before passing arguments, so use `tri new -- -demo` for leading-dash names (`2026-12-01--demo`), and quote it as `tri '--' list` (or pass `tri -- -- list`) to search literally for `"list"` instead of running `tri list`.

### Git Workflows

Requires **Git for Windows** on `PATH`. If Git fails, `tri` reports the error and leaves your current directory unchanged.

```powershell
# Clone repositories (explicit or URL shorthand — HTTPS, HTTP, SSH, git@)
tri clone https://github.com/tobi/try.git
tri clone https://github.com/tobi/try.git my-copy
tri https://github.com/tobi/try.git

# Review GitHub Pull Requests directly (fetches refs/pull/<id>/head & checks out detached HEAD)
tri https://github.com/owner/repo/pull/123
tri https://github.com/owner/repo/pull/123/files   # Also accepts /commits, /checks, /changes, ?query, #anchor

# Detached Git worktrees (explicit, local path shorthand, or current directory)
tri worktree 'D:\projects\my-repo' experiment
tri 'D:\projects\my-repo' experiment
tri . experiment                                   # Inside Git repo: detached worktree (uses repo root name)
                                                   # Outside Git repo: falls back to creating a regular dated directory
```

**Worktree lifecycle hygiene:**
- When deleting (or batch-deleting via `Ctrl-D`) a worktree created by `tri`, `git worktree prune` runs automatically against the main repository.
- When renaming (`tri rename`), graduating (`tri graduate`), or migrating (`tri migrate`) a Git worktree, `tri` uses `git worktree move` (or falls back to safe move + `git worktree repair`) so `.git` links remain intact.
- Ready to keep your worktree changes? Run `git switch -c my-branch` inside the worktree.

### Configuration

| Setting | Priority / Default | Example |
| --- | --- | --- |
| **Tries root** | `-Path` > `$env:TRY_PATH` > `~/src/tries` | `$env:TRY_PATH = 'D:\experiments'` |
| **Graduate root** | `-Destination` > `$env:TRY_GRADUATE_PATH` > parent of tries root *(or `$HOME` if tries root is a drive root)* | `$env:TRY_GRADUATE_PATH = 'D:\projects'` |

```powershell
# Current session
$env:TRY_PATH = 'D:\experiments'
$env:TRY_GRADUATE_PATH = 'D:\projects'

# Single-command overrides
tri -Path 'D:\experiments'
tri graduate 2026-12-01-api-gateway-bench -Destination 'D:\projects'
tri graduate 2026-12-01-api-gateway-bench 'D:\projects\api-gateway'

# Persist across future terminals (reopen PowerShell to apply)
[Environment]::SetEnvironmentVariable('TRY_PATH', 'D:\experiments', 'User')
[Environment]::SetEnvironmentVariable('TRY_GRADUATE_PATH', 'D:\projects', 'User')
```

---

## PowerShell Automation & Scripting

`tri list` emits structured PowerShell objects (`Name`, `Path`, `LastUsed`, `Score`), and the module exports idiomatic verb-noun cmdlet functions for clean automation:

```powershell
# Pipeline queries
tri list api | Select-Object Name, Score, LastUsed | Format-Table -AutoSize

# Strict non-interactive navigation (never guesses on ambiguity, never auto-creates)
tri cd api-gateway-bench -NonInteractive

# Exported PowerShell functions
New-TryProject    -Name 'demo' -Path 'D:\experiments'              # Returns DirectoryInfo without changing CWD
Get-TryProject    -Query 'demo' -Path 'D:\experiments'
Enter-TryProject  -Name '2026-12-01-demo' -Path 'D:\experiments'
Rename-TryProject -Name '2026-12-01-demo' -NewName 'demo-v2' -Path 'D:\experiments'
Move-TryProject   -Name '2026-12-01-demo-v2' -Destination 'D:\projects' -Path 'D:\experiments'
Import-TryProject -SourcePath 'D:\old-lab' -Path 'D:\experiments'
Remove-TryProject -Name '2026-12-01-demo-v2' -Path 'D:\experiments'  # Supports -WhatIf and -Confirm
```

**Non-interactive matching rules:** `tri cd <name> -NonInteractive` prefers a unique exact match against the full directory name or date-stripped slug (with whitespace normalized to `-`), then falls back to a unique fuzzy match. Ambiguous matches or zero matches throw a descriptive error.

---

## Architecture, Performance & Safety

Measured on `v1.2.0` (Windows, precompiled DLL installed via `.\install.ps1`):

| Benchmark | Result | Notes |
| --- | --- | --- |
| **Cold start — PowerShell 7.6 (`pwsh`)** | **184 ms** | Down from 838 ms before precompiled DLL caching |
| **Cold start — Windows PowerShell 5.1** | **117 ms** | Down from 203 ms before precompiled DLL caching |
| **Warm call (same terminal session)** | **~0 ms** | Type already loaded in AppDomain / AssemblyLoadContext |
| **5,000 directories end-to-end (`LoadItems + Rank`)** | **13–17 ms** | Single-level enumeration, zero recursive disk crawl |
| **5,000 directories pure fuzzy `Rank`** | **3–4 ms** | Pooled workspace + optimal DP subsequence bounds |
| **Automated test suite** | **43 / 43 passing** | Verified on both PowerShell 7 and Windows PowerShell 5.1 |

<details>
<summary><strong>Engine & Metadata Architecture</strong></summary>

- **Runtime-tagged precompiled DLL cache:** `install.ps1` compiles `TryWindows\Engine.cs` into `bin\TryWindows.Engine.<runtime><major>.<hash>.dll` — where `<runtime>` is `netcore` (PS 7+) or `netfx` (PS 5.1) and `<hash>` is the first 12 hex characters of the SHA-256 of `Engine.cs`. Uninstalled module imports cache into `%LOCALAPPDATA%\TryWindows\cache` automatically and fall back to in-memory `Add-Type` if the cache is read-only. No external .NET SDK is required.
- **Non-greedy DP fuzzy scorer:** `Engine.Rank` normalizes whitespace to `-`, evaluates both the full directory name and the date-stripped slug (taking the higher score), and uses exact Dynamic Programming with forward/backward subsequence bounds to reward string-start (`+3.5`), word-boundary (`+2.5`), consecutive runs (`+4.5`), tight proximity, and exact matches (`+1000`), blended with recency decay (`4 / sqrt(hours + 1)`).
- **Atomic visit metadata (`.try-windows.json`):** Recent-use timestamps live in `<root>\.try-windows.json` so `tri` never mutates your project folders' modification times. Updates acquire an exclusive `.try-windows.lock`, write a temp file, atomically swap via `File.Replace`, and automatically prune entries for directories that no longer exist.

</details>

<details>
<summary><strong>Windows Security & Filesystem Guarantees</strong></summary>

- **Zero code evaluation:** `tri` never calls `Invoke-Expression` or emits shell strings to `eval`. Remaining arguments are captured literally (`PositionalBinding=$false`), and external `git` calls always pass `--` before user-supplied paths or URLs.
- **Literal path handling:** All PowerShell file operations use `-LiteralPath` or `[WildcardPattern]::Escape(...)`, safely handling directories containing `[brackets]`, spaces, single quotes, and CJK/Unicode names.
- **Safe deletion (`DeleteDirectorySafe`):** Uses an iterative bottom-up stack traversal (immune to stack overflow on deep `node_modules` trees), clears `ReadOnly` attributes, and checks `FileAttributes.ReparsePoint` on the root and every nested subdirectory so symbolic links and junctions are unlinked without ever traversing into or deleting their targets.
- **Safe cross-volume moves (`MoveDirectorySafe`):** Uses atomic `Directory.Move` on the same volume. Across volumes, performs a file-by-file copy that explicitly rejects reparse points/junctions (rolling back partial copies on failure) before safely removing the source.
- **Windows naming rules:** Rejects Windows reserved device names (`CON`, `PRN`, `AUX`, `NUL`, `COM1–9`, `LPT1–9`), invalid filename characters, trailing dots/spaces, `.try-windows*` prefixes, and slugs exceeding 120 characters (255 total). Case-only renames on NTFS are handled cleanly via a two-step temporary move.

</details>

---

## Development, Testing, Uninstall & Attribution

### Run the Test Suite

```powershell
pwsh -NoProfile -File .\tests\run.ps1
powershell -NoProfile -File .\tests\run.ps1
```

All **43 tests** execute inside isolated temporary directories using local Git repositories (zero network dependency) and clean up automatically.

### Uninstall

Close any PowerShell window that has loaded `TryWindows`, then delete the installed module folders (and optional DLL cache):

```powershell
$docs = [Environment]::GetFolderPath('MyDocuments')
Remove-Item -LiteralPath (Join-Path $docs 'PowerShell\Modules\TryWindows') -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item -LiteralPath (Join-Path $docs 'WindowsPowerShell\Modules\TryWindows') -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item -LiteralPath "$env:LOCALAPPDATA\TryWindows\cache" -Recurse -Force -ErrorAction SilentlyContinue
```

Your project directories and `.try-windows.json` metadata are stored separately and remain untouched.

### License & Attribution

Released under the [MIT License](LICENSE).

Heartfelt thanks to **Tobias Lütke ([@tobi](https://github.com/tobi))** for creating [`tobi/try`](https://github.com/tobi/try). Its clean idea and UX inspired this Windows/PowerShell port, and the fuzzy scoring in `TryWindows/Engine.cs` adapts upstream `lib/fuzzy.rb`; the original copyright notice and MIT license are preserved in [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).
