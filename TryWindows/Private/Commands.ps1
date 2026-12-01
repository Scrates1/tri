function Show-TryHelp {
    @'
tri - experiment directories, native to Windows

  tri                               Browse, filter, select or create a project
  tri redis                         Open the picker with a search query
  tri new my idea                   Create YYYY-MM-DD-my-idea and enter it
  tri cd redis                      Pick an existing matching project
  tri cd exact-name -NonInteractive Enter an unambiguous match in scripts
  tri list [query]                  Return matching projects as PowerShell objects
  tri delete <name>                 Delete a project directory (alias: rm)
  tri rename <old> <new>            Rename a project directory (alias: mv)
  tri graduate <name> [target]      Move a project to graduate root (alias: grad)
  tri migrate <dir> [name]          Import an existing directory into tries
  tri clone <url> [name]            Clone a repository and enter it
  tri <https-or-ssh-url>            Shorthand for clone; GitHub PR URLs work too
  tri worktree <repo> [name]        Create a detached Git worktree and enter it
  tri . [name]                      Worktree in Git repo, or new project otherwise
  tri root                          Print the project root
  tri help                          Show this help

  Use -- before names starting with -, e.g. tri new -- -demo
  -Path D:\experiments              Override the root for one command
  -Destination D:\projects          Override graduate destination for one command
  $env:TRY_PATH = 'D:\experiments'        Set the root for this session
  $env:TRY_GRADUATE_PATH = 'D:\projects'  Set graduate destination for this session

Default root: ~/src/tries
Picker: type to search; Left/Right/Home/End/Ctrl-A/Ctrl-E to edit;
        arrows/Ctrl-P/Ctrl-N/Ctrl-J/Ctrl-K to move; Enter to select;
        Ctrl-D to mark/delete (supports multi-mark); Ctrl-R to rename;
        Ctrl-G to graduate; Ctrl-U to clear; Ctrl-W to erase a word;
        Esc/Ctrl-C to cancel.
PowerShell reserves the word "try", so this module uses "tri".
'@
}

function tri {
    # Keep remaining words literal: never evaluate project names or Git URLs as code.
    [CmdletBinding(PositionalBinding=$false)]
    param(
        [Parameter(Position=0,ValueFromRemainingArguments=$true)][string[]]$Words,
        [string]$Path,
        [string]$Destination,
        [switch]$NonInteractive
    )
    $words = @($Words | Where-Object { $null -ne $_ })
    $literalQuery = $false
    if ($words.Count -gt 0 -and $words[0] -eq '--') {
        $literalQuery = $true
        if ($words.Count -gt 1) { $words = @($words[1..($words.Count - 1)]) } else { $words = @() }
    }
    if (-not $literalQuery -and $words.Count -gt 0 -and $words[0] -in @('help','--help','-h')) { Show-TryHelp; return }
    if (-not $literalQuery -and $words.Count -gt 0 -and $words[0] -in @('--version','version')) { 'tri 1.2.0'; return }
    $root = Get-TryRoot $Path
    $command = if (-not $literalQuery -and $words.Count -gt 0) { $words[0] } else { '' }
    $rest = @()
    if (-not $literalQuery -and $words.Count -gt 1) {
        $rest = @($words[1..($words.Count - 1)])
        if ($rest.Count -gt 0 -and $rest[0] -eq '--') {
            if ($rest.Count -gt 1) { $rest = @($rest[1..($rest.Count - 1)]) } else { $rest = @() }
        }
    }
    $created = $null
    switch ($command) {
        'root' { $root; return }
        'list' { Get-TryProject -Query ($rest -join ' ') -Path $root; return }
        'new' {
            if ($rest.Count -eq 0) { throw 'Usage: tri new <name>' }
            $created = New-TryProject -Name ($rest -join ' ') -Path $root
        }
        { $_ -in @('delete', 'rm') } {
            if ($rest.Count -eq 0) { throw 'Usage: tri delete <name>' }
            Remove-TryProject -Name ($rest -join ' ') -Path $root
            return
        }
        { $_ -in @('rename', 'mv') } {
            if ($rest.Count -ne 2) { throw 'Usage: tri rename <old-name> <new-name>' }
            $renamed = Rename-TryProject -Name $rest[0] -NewName $rest[1] -Path $root
            Write-Host $renamed.FullName
            return
        }
        { $_ -in @('graduate', 'grad') } {
            if ($rest.Count -lt 1 -or $rest.Count -gt 2) { throw 'Usage: tri graduate <name> [new-name-or-path]' }
            $gradTarget = if ($rest.Count -eq 2) { $rest[1] } else { '' }
            $graduated = Move-TryProject -Name $rest[0] -NewName $gradTarget -Destination $Destination -Path $root
            Set-Location -LiteralPath $graduated.FullName -ErrorAction Stop
            Write-Host $graduated.FullName
            return
        }
        'migrate' {
            if ($rest.Count -lt 1 -or $rest.Count -gt 2) { throw 'Usage: tri migrate <dir> [name]' }
            $migrateName = if ($rest.Count -eq 2) { $rest[1] } else { '' }
            $created = Import-TryProject -SourcePath $rest[0] -Name $migrateName -Path $root
        }
        'clone' {
            if ($rest.Count -lt 1 -or $rest.Count -gt 2) { throw 'Usage: tri clone <url> [name]' }
            $cloneName = if ($rest.Count -eq 2) { $rest[1] } else { '' }
            $created = New-TryClone -Repository $rest[0] -Name $cloneName -Root $root
        }
        'worktree' {
            if ($rest.Count -lt 1 -or $rest.Count -gt 2) { throw 'Usage: tri worktree <repository> [name]' }
            $worktreeName = if ($rest.Count -eq 2) { $rest[1] } else { '' }
            $created = New-TryWorktree -Repository $rest[0] -Name $worktreeName -Root $root
        }
        default {
            if (-not $literalQuery -and $command -match '^(https?://|ssh://|git@)') {
                if ($rest.Count -gt 1) { throw 'Usage: tri <url> [name]' }
                $cloneName = if ($rest.Count -eq 1) { $rest[0] } else { '' }
                $created = New-TryClone -Repository $command -Name $cloneName -Root $root
            } elseif (-not $literalQuery -and $command -eq '.') {
                if ($rest.Count -gt 1) { throw 'Usage: tri . [name]' }
                $worktreeName = if ($rest.Count -eq 1) { $rest[0] } else { '' }
                $loc = Get-Location
                if ($loc.Provider.Name -eq 'FileSystem' -and (Test-TryGitRepository -Path $loc.ProviderPath)) {
                    $created = New-TryWorktree -Repository '.' -Name $worktreeName -Root $root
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
                    $created = New-TryProject -Name $fallbackName -Path $root
                }
            } elseif (-not $literalQuery -and $command -match '^(\.\.?[/\\]|[a-zA-Z]:[/\\]|\\\\)') {
                if ($rest.Count -gt 1) { throw 'Usage: tri <repository-path> [name]' }
                $worktreeName = if ($rest.Count -eq 1) { $rest[0] } else { '' }
                $created = New-TryWorktree -Repository $command -Name $worktreeName -Root $root
            } else {
                $existingOnly = (-not $literalQuery) -and ($command -eq 'cd')
                $query = if ($existingOnly) { $rest -join ' ' } else { $words -join ' ' }
                $statusMessage = ''
                $gradRoot = if (-not $NonInteractive) { Get-TryGraduateRoot -Destination $Destination -Root $root } else { '' }
                while ($true) {
                    $selection = Select-TryProject -Query $query -Root $root -NonInteractive:$NonInteractive -ExistingOnly:$existingOnly -StatusMessage $statusMessage -GraduateRoot $gradRoot
                    $statusMessage = ''
                    if ($selection.Action -eq 'Cancel') { return }
                    if ($selection.Action -eq 'Delete') {
                        $warnList = New-Object System.Collections.ArrayList
                        try {
                            Remove-TryProject -Name $selection.Value -Path $root -Confirm:$false -WarningVariable +warnList -WarningAction SilentlyContinue
                            if ($warnList.Count -gt 0) {
                                $statusMessage = [string]$warnList[0]
                            } else {
                                $statusMessage = "Deleted $($selection.Value)"
                            }
                        } catch {
                            $statusMessage = "Delete failed: $($_.Exception.Message)"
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
                                Remove-TryProject -Name $itemName -Path $root -Confirm:$false -WarningVariable +warnList -WarningAction SilentlyContinue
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
                            $statusMessage = "Deleted $deletedCount $noun; failed ($failedCount): $firstError"
                        } elseif ($warnList.Count -gt 0) {
                            $statusMessage = "Deleted $deletedCount $noun ($($warnList[0]))"
                        } else {
                            $statusMessage = "Deleted $deletedCount $noun"
                        }
                        $query = if ($null -ne $selection.Query) { $selection.Query } else { '' }
                        if ($NonInteractive) { return }
                        continue
                    }
                    if ($selection.Action -eq 'Rename') {
                        $warnList = New-Object System.Collections.ArrayList
                        try {
                            Rename-TryProject -Name $selection.Value -NewName $selection.Target -Path $root -WarningVariable +warnList -WarningAction SilentlyContinue | Out-Null
                            if ($warnList.Count -gt 0) {
                                $statusMessage = [string]$warnList[0]
                            } else {
                                $statusMessage = "Renamed to $($selection.Target)"
                            }
                        } catch {
                            $statusMessage = "Rename failed: $($_.Exception.Message)"
                        }
                        $query = if ($null -ne $selection.Query) { $selection.Query } else { '' }
                        if ($NonInteractive) { return }
                        continue
                    }
                    if ($selection.Action -eq 'Graduate') {
                        $warnList = New-Object System.Collections.ArrayList
                        try {
                            $gradTarget = if ($null -ne $selection.Target) { $selection.Target } else { '' }
                            $moved = Move-TryProject -Name $selection.Value -NewName $gradTarget -Destination $gradRoot -Path $root -WarningVariable +warnList -WarningAction SilentlyContinue
                            if ($warnList.Count -gt 0) {
                                $statusMessage = "Graduated to $($moved.FullName) ($($warnList[0]))"
                            } else {
                                $statusMessage = "Graduated to $($moved.FullName)"
                            }
                        } catch {
                            $statusMessage = "Graduate failed: $($_.Exception.Message)"
                        }
                        $query = if ($null -ne $selection.Query) { $selection.Query } else { '' }
                        if ($NonInteractive) { return }
                        continue
                    }
                    if ($selection.Action -eq 'Create') {
                        $created = New-TryProject -Name $selection.Value -Path $root
                        break
                    }
                    Enter-TryProject -Name $selection.Value -Path $root
                    Write-Host (Get-Location).Path
                    return
                }
            }
        }
    }
    Enter-TryProject -Name $created.Name -Path $root
    Write-Host $created.FullName
}
