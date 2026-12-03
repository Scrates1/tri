function Show-TriHelp {
    @'
tri - experiment directories, native to Windows

  tri                               Browse, filter, select or create a project
  tri redis                         Open the picker with a search query
  tri '--' list                     Search for "list" instead of running a subcommand
  tri new my idea                   Create YYYY-MM-DD-my-idea and enter it
  tri cd redis                      Pick an existing matching project
  tri cd exact-name -NonInteractive Enter an unambiguous match in scripts
  tri list [query]                  Return matching projects as PowerShell objects
  tri delete <name> [-Force]        Delete a project directory (alias: rm)
  tri rename <old> <new>            Rename a project directory (alias: mv)
  tri graduate <name> [target]      Move a project to graduate root (alias: grad)
  tri migrate <dir> [name]          Import an existing directory into tries
  tri clone <url> [name]            Clone a repository and enter it
  tri <https-or-ssh-url> [name]     Shorthand for clone; GitHub PR URLs work too
  tri worktree <repo> [name]        Create a detached Git worktree and enter it
  tri <repo-path> [name]            Shorthand for worktree from a local repo path
  tri . [name]                      Worktree in Git repo, or new project otherwise
  tri root                          Print the project root
  tri version                       Print the tri version (alias: --version)
  tri help                          Show this help (aliases: --help, -h)

  Use -- before names starting with -, e.g. tri new -- -demo
  -Path D:\experiments              Override the root for one command
  -Destination D:\projects          Override graduate destination for one command
  -Force                            Skip confirmation on tri delete / tri rm
  -NonInteractive                   Require an unambiguous match without opening TUI
  $env:TRI_PATH = 'D:\experiments'        Set the root for this session
  $env:TRI_GRADUATE_PATH = 'D:\projects'  Set graduate destination for this session

Default root: ~/src/tries
Picker: type to search; Left/Right/Home/End/Delete/Ctrl-A/Ctrl-E to edit;
        arrows/PageUp/PageDown/Ctrl-P/Ctrl-N/Ctrl-J/Ctrl-K to move; Enter to select;
        Ctrl-D to mark/delete (supports multi-mark); Ctrl-R to rename;
        Ctrl-G to graduate; Ctrl-U to clear; Ctrl-W to erase a word;
        Esc/Ctrl-C to cancel.
PowerShell reserves the word "try", so this module uses "tri".
'@
}

function Test-TriSubcommandHelpEscaped {
    param($Invocation)
    try {
        if ($null -eq $Invocation) { return $false }
        $line = $Invocation.Line
        $offset = $Invocation.OffsetInLine - 1
        if ([string]::IsNullOrEmpty($line) -or $offset -lt 0 -or $offset -ge $line.Length) { return $false }
        $tokens = $null
        $parseErrors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseInput($line, [ref]$tokens, [ref]$parseErrors)
        if ($null -eq $ast -or $null -eq $tokens) { return $false }
        $cmdAst = $ast.Find({
            param($n)
            $n -is [System.Management.Automation.Language.CommandAst] -and $n.Extent.StartOffset -eq $offset
        }, $true)
        if ($null -eq $cmdAst) { return $false }
        $startOff = $cmdAst.Extent.StartOffset
        $endOff = $cmdAst.Extent.EndOffset
        foreach ($tok in $tokens) {
            if ($tok.Extent.StartOffset -lt $startOff) { continue }
            if ($tok.Extent.EndOffset -gt $endOff) { break }
            if ($tok.Kind -eq [System.Management.Automation.Language.TokenKind]::MinusMinus) {
                return $true
            }
            if ($tok.Text -in @('-h', '--help')) {
                return $false
            }
        }
    } catch {
        # Best-effort inspection only.
    }
    return $false
}

function tri {
<#
.SYNOPSIS
    Manage dated experiment directories natively in PowerShell.

.DESCRIPTION
    tri creates, searches, enters, renames, graduates, migrates, and removes
    dated experiment directories (YYYY-MM-DD-name) under ~/src/tries or $env:TRI_PATH.
    Supports interactive fuzzy selection, Git clone / GitHub PR checkouts,
    detached Git worktrees, and scriptable non-interactive commands.

.PARAMETER Words
    Subcommand and arguments, or a fuzzy search query for the interactive picker.
    Subcommands include: new, cd, list, delete (rm), rename (mv), graduate (grad),
    migrate, clone, worktree, root, version (--version), and help (--help, -h).

.PARAMETER Path
    Override the tries root directory for this command (default: $env:TRI_PATH or ~/src/tries).

.PARAMETER Destination
    Override the graduate destination root directory for this command
    (default: $env:TRI_GRADUATE_PATH or parent of the tries root).

.PARAMETER NonInteractive
    Resolve an unambiguous project match without opening the interactive TUI.

.PARAMETER Force
    Skip the interactive confirmation prompt when deleting a project with tri delete / tri rm.

.EXAMPLE
    tri
    Opens the interactive fuzzy picker.

.EXAMPLE
    tri new api gateway bench
    Creates YYYY-MM-DD-api-gateway-bench and enters it.

.EXAMPLE
    tri delete my-old-exp -Force
    Deletes the unambiguous project matching my-old-exp without prompting.

.EXAMPLE
    tri list redis
    Returns ranked matching project objects for PowerShell pipelines.

.LINK
    https://github.com/Scrates1/tri
#>
    # Keep remaining words literal: never evaluate project names or Git URLs as code.
    [CmdletBinding(PositionalBinding=$false)]
    param(
        [Parameter(Position=0,ValueFromRemainingArguments=$true)][string[]]$Words,
        [string]$Path,
        [string]$Destination,
        [switch]$NonInteractive,
        [switch]$Force
    )
    $words = @($Words | Where-Object { $null -ne $_ })
    $literalQuery = $false
    if ($words.Count -gt 0 -and $words[0] -eq '--') {
        $literalQuery = $true
        if ($words.Count -gt 1) { $words = @($words[1..($words.Count - 1)]) } else { $words = @() }
    }
    if (-not $literalQuery -and $words.Count -gt 0 -and $words[0] -in @('help','--help','-h')) { Show-TriHelp; return }
    if (-not $literalQuery -and $words.Count -gt 0 -and $words[0] -in @('--version','version')) {
        $moduleInfo = $MyInvocation.MyCommand.Module
        $triVersion = if ($null -ne $moduleInfo -and $null -ne $moduleInfo.Version) { $moduleInfo.Version.ToString() } else { '1.3.1' }
        "tri $triVersion"
        return
    }
    $knownSubcommands = @('new', 'list', 'cd', 'delete', 'rm', 'rename', 'mv', 'graduate', 'grad', 'migrate', 'clone', 'worktree', '.', 'root')
    $command = if (-not $literalQuery -and $words.Count -gt 0) { $words[0] } else { '' }
    $rest = @()
    if (-not $literalQuery -and $words.Count -gt 1) {
        $rawRest = @($words[1..($words.Count - 1)])
        if ($command -in $knownSubcommands -and $rawRest.Count -gt 0 -and $rawRest[0] -ne '--') {
            $hasHelpFlag = $false
            foreach ($arg in $rawRest) {
                if ($arg -eq '--') { break }
                if ($arg -in @('-h', '--help')) {
                    $hasHelpFlag = $true
                    break
                }
            }
            if ($hasHelpFlag -and -not (Test-TriSubcommandHelpEscaped $MyInvocation)) {
                Show-TriHelp
                return
            }
        }
        $rest = $rawRest
        if ($rest.Count -gt 0 -and $rest[0] -eq '--') {
            if ($rest.Count -gt 1) { $rest = @($rest[1..($rest.Count - 1)]) } else { $rest = @() }
        }
    }
    $root = Get-TriRoot $Path
    $created = $null
    switch ($command) {
        'root' { $root; return }
        'list' { Get-TriProject -Query ($rest -join ' ') -Path $root; return }
        'new' {
            if ($rest.Count -eq 0) { throw 'Usage: tri new <name>' }
            $created = New-TriProject -Name ($rest -join ' ') -Path $root
        }
        { $_ -in @('delete', 'rm') } {
            if ($rest.Count -eq 0) { throw 'Usage: tri delete <name> [-Force]' }
            $resolvedName = Resolve-TriTargetName -Query ($rest -join ' ') -Root $root
            $targetFullPath = Join-Path $root $resolvedName
            if (-not $Force) {
                if ($NonInteractive -or [Console]::IsInputRedirected -or [Console]::IsOutputRedirected) {
                    throw 'Pass -Force to delete non-interactively.'
                }
                $answer = Read-Host "Delete '$targetFullPath'? [y/N]"
                if ($null -eq $answer -or $answer.Trim() -notmatch '^(?i:y|yes)$') {
                    Write-Host 'Canceled.'
                    return
                }
            }
            Remove-TriProject -Name $resolvedName -Path $root -Confirm:$false
            Write-Host "Deleted $targetFullPath"
            return
        }
        { $_ -in @('rename', 'mv') } {
            if ($rest.Count -lt 2) { throw 'Usage: tri rename <old-name> <new-name>' }
            $resolvedName = Resolve-TriTargetName -Query $rest[0] -Root $root
            $newName = ($rest[1..($rest.Count - 1)] -join ' ')
            $renamed = Rename-TriProject -Name $resolvedName -NewName $newName -Path $root
            Write-Host $renamed.FullName
            return
        }
        { $_ -in @('graduate', 'grad') } {
            if ($rest.Count -lt 1) { throw 'Usage: tri graduate <name> [new-name-or-path]' }
            $resolvedName = Resolve-TriTargetName -Query $rest[0] -Root $root
            $gradTarget = if ($rest.Count -ge 2) { ($rest[1..($rest.Count - 1)] -join ' ') } else { '' }
            $graduated = Move-TriProject -Name $resolvedName -NewName $gradTarget -Destination $Destination -Path $root
            Set-Location -LiteralPath $graduated.FullName -ErrorAction Stop
            [Environment]::CurrentDirectory = (Get-Location -PSProvider FileSystem).ProviderPath
            Write-Host $graduated.FullName
            return
        }
        'migrate' {
            if ($rest.Count -lt 1) { throw 'Usage: tri migrate <dir> [name]' }
            $migrateName = if ($rest.Count -ge 2) { ($rest[1..($rest.Count - 1)] -join ' ') } else { '' }
            $created = Import-TriProject -SourcePath $rest[0] -Name $migrateName -Path $root
        }
        'clone' {
            if ($rest.Count -lt 1) { throw 'Usage: tri clone <url> [name]' }
            $cloneName = if ($rest.Count -ge 2) { ($rest[1..($rest.Count - 1)] -join ' ') } else { '' }
            $created = New-TriClone -Repository $rest[0] -Name $cloneName -Root $root
        }
        'worktree' {
            if ($rest.Count -lt 1) { throw 'Usage: tri worktree <repository> [name]' }
            $worktreeName = if ($rest.Count -ge 2) { ($rest[1..($rest.Count - 1)] -join ' ') } else { '' }
            $created = New-TriWorktree -Repository $rest[0] -Name $worktreeName -Root $root
        }
        default {
            if (-not $literalQuery -and $command -match '^(https?://|ssh://|git@)') {
                $cloneName = if ($rest.Count -ge 1) { ($rest -join ' ') } else { '' }
                $created = New-TriClone -Repository $command -Name $cloneName -Root $root
            } elseif (-not $literalQuery -and $command -eq '.') {
                $worktreeName = if ($rest.Count -ge 1) { ($rest -join ' ') } else { '' }
                $loc = Get-Location
                if ($loc.Provider.Name -eq 'FileSystem' -and (Test-TriGitRepository -Path $loc.ProviderPath)) {
                    $created = New-TriWorktree -Repository '.' -Name $worktreeName -Root $root
                } else {
                    if (-not [string]::IsNullOrWhiteSpace($worktreeName)) {
                        $fallbackName = $worktreeName
                    } elseif ($loc.Provider.Name -eq 'FileSystem') {
                        $trimmedDir = $loc.ProviderPath.TrimEnd('\', '/')
                        $fallbackName = if ($trimmedDir -match '^[a-zA-Z]:$') { '' } else { Split-Path -Leaf $trimmedDir }
                    } else {
                        $fallbackName = ''
                    }
                    if ([string]::IsNullOrWhiteSpace($fallbackName)) {
                        throw 'Cannot derive a project name from the current directory. Pass a name explicitly.'
                    }
                    $created = New-TriProject -Name $fallbackName -Path $root
                }
            } elseif (-not $literalQuery -and $command -match '^(\.\.?[/\\]|~[/\\]|[a-zA-Z]:[/\\]|\\\\)') {
                $worktreeName = if ($rest.Count -ge 1) { ($rest -join ' ') } else { '' }
                $created = New-TriWorktree -Repository $command -Name $worktreeName -Root $root
            } else {
                $existingOnly = (-not $literalQuery) -and ($command -eq 'cd')
                $query = if ($existingOnly) { $rest -join ' ' } else { $words -join ' ' }
                $statusMessage = ''
                $selectedIndex = 0
                $scrollTop = 0
                $pendingSelectedName = ''
                $gradRoot = if (-not $NonInteractive) { Get-TriGraduateRoot -Destination $Destination -Root $root } else { '' }
                while ($true) {
                    $selection = Select-TriProject -Query $query -Root $root -NonInteractive:$NonInteractive -ExistingOnly:$existingOnly -StatusMessage $statusMessage -GraduateRoot $gradRoot -InitialSelected $selectedIndex -InitialScrollTop $scrollTop -InitialSelectedName $pendingSelectedName
                    $statusMessage = ''
                    $pendingSelectedName = ''
                    if ($null -ne $selection.PSObject.Properties['SelectedIndex']) { $selectedIndex = [int]$selection.SelectedIndex }
                    if ($null -ne $selection.PSObject.Properties['ScrollTop']) { $scrollTop = [int]$selection.ScrollTop }
                    if ($selection.Action -eq 'Cancel') { return }
                    if ($selection.Action -eq 'Delete') {
                        $warnList = New-Object System.Collections.ArrayList
                        try {
                            Remove-TriProject -Name $selection.Value -Path $root -Confirm:$false -WarningVariable +warnList -WarningAction SilentlyContinue
                            if ($warnList.Count -gt 0) {
                                $statusMessage = "WARN: $([string]$warnList[0])"
                            } else {
                                $statusMessage = "WARN: Deleted $($selection.Value)"
                            }
                        } catch {
                            $statusMessage = "ERR: Delete failed: $($_.Exception.Message)"
                        }
                        $query = if ($null -ne $selection.Query) { $selection.Query } else { '' }
                        if ($NonInteractive) { return }
                        continue
                    }
                    if ($selection.Action -eq 'DeleteMany') {
                        $targetsToDelete = @($selection.Values | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
                        $deletedCount = 0
                        $failedCount = 0
                        $firstError = ''
                        $warnList = New-Object System.Collections.ArrayList
                        foreach ($itemName in $targetsToDelete) {
                            try {
                                Remove-TriProject -Name $itemName -Path $root -Confirm:$false -WarningVariable +warnList -WarningAction SilentlyContinue
                                $deletedCount++
                            } catch {
                                $failedCount++
                                if ([string]::IsNullOrEmpty($firstError)) {
                                    $firstError = $_.Exception.Message
                                }
                            }
                        }
                        $noun = if ($deletedCount -eq 1) { 'project' } else { 'projects' }
                        if ($failedCount -gt 0) {
                            $statusMessage = "ERR: Deleted $deletedCount $noun; failed ($failedCount): $firstError"
                        } elseif ($warnList.Count -gt 0) {
                            $statusMessage = "WARN: Deleted $deletedCount $noun ($($warnList[0]))"
                        } else {
                            $statusMessage = "WARN: Deleted $deletedCount $noun"
                        }
                        $query = if ($null -ne $selection.Query) { $selection.Query } else { '' }
                        if ($NonInteractive) { return }
                        continue
                    }
                    if ($selection.Action -eq 'Rename') {
                        $warnList = New-Object System.Collections.ArrayList
                        try {
                            $renamed = Rename-TriProject -Name $selection.Value -NewName $selection.Target -Path $root -WarningVariable +warnList -WarningAction SilentlyContinue
                            if ($null -ne $renamed) {
                                $pendingSelectedName = $renamed.Name
                            }
                            $renamedLabel = if ($null -ne $renamed) { $renamed.Name } else { $selection.Target }
                            if ($warnList.Count -gt 0) {
                                $statusMessage = "WARN: $([string]$warnList[0])"
                            } else {
                                $statusMessage = "OK: Renamed to $renamedLabel"
                            }
                        } catch {
                            $statusMessage = "ERR: Rename failed: $($_.Exception.Message)"
                        }
                        $query = if ($null -ne $selection.Query) { $selection.Query } else { '' }
                        if ($NonInteractive) { return }
                        continue
                    }
                    if ($selection.Action -eq 'Graduate') {
                        $warnList = New-Object System.Collections.ArrayList
                        try {
                            $gradTarget = if ($null -ne $selection.Target) { $selection.Target } else { '' }
                            $moved = Move-TriProject -Name $selection.Value -NewName $gradTarget -Destination $gradRoot -Path $root -WarningVariable +warnList -WarningAction SilentlyContinue
                            if ($warnList.Count -gt 0) {
                                $statusMessage = "WARN: Graduated to $($moved.FullName) ($($warnList[0]))"
                            } else {
                                $statusMessage = "OK: Graduated to $($moved.FullName)"
                            }
                        } catch {
                            $statusMessage = "ERR: Graduate failed: $($_.Exception.Message)"
                        }
                        $query = if ($null -ne $selection.Query) { $selection.Query } else { '' }
                        if ($NonInteractive) { return }
                        continue
                    }
                    if ($selection.Action -eq 'Create') {
                        $created = New-TriProject -Name $selection.Value -Path $root
                        break
                    }
                    Enter-TriProject -Name $selection.Value -Path $root
                    Write-Host (Get-Location).Path
                    return
                }
            }
        }
    }
    Enter-TriProject -Name $created.Name -Path $root
    Write-Host $created.FullName
}
