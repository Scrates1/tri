function Invoke-TriGit {
    param([string[]]$Arguments)
    $gitCommand = Get-Command git -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $gitCommand) { throw 'Git is required for clone and worktree. Install Git for Windows first.' }
    & $gitCommand.Source @Arguments | Out-Host
    if ($LASTEXITCODE -ne 0) { throw "Git failed with exit code $LASTEXITCODE. The project was not entered." }
}

function Test-TriGitRepository {
    param([Parameter(Mandatory=$true)][string]$Path)
    if (-not [IO.Directory]::Exists($Path)) { return $false }
    $gitCommand = Get-Command git -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $gitCommand) { return $false }
    $prevEap = $ErrorActionPreference
    try {
        $ErrorActionPreference = 'Continue'
        $lines = @(& $gitCommand.Source -C $Path rev-parse --is-inside-work-tree 2>$null)
        if ($LASTEXITCODE -ne 0 -or $lines.Count -eq 0) { return $false }
        return ([string]$lines[0]).Trim() -eq 'true'
    } catch {
        return $false
    } finally {
        $ErrorActionPreference = $prevEap
    }
}

function Get-TriWorktreeGitDir {
    param([Parameter(Mandatory=$true)][string]$ProjectPath)
    try {
        $dotGit = Join-Path $ProjectPath '.git'
        if (-not [IO.File]::Exists($dotGit)) { return $null }
        $content = [IO.File]::ReadAllText($dotGit)
        if ($content -notmatch '(?m)^\s*gitdir:\s*(.+?)\s*$') { return $null }
        $rawGitDir = $Matches[1].Trim()
        if ([string]::IsNullOrWhiteSpace($rawGitDir)) { return $null }
        if ([IO.Path]::IsPathRooted($rawGitDir)) {
            $resolvedGitDir = [IO.Path]::GetFullPath($rawGitDir)
        } else {
            $resolvedGitDir = [IO.Path]::GetFullPath((Join-Path $ProjectPath $rawGitDir))
        }
        $resolvedGitDir = $resolvedGitDir.TrimEnd('\', '/')
        $worktreesDir = [IO.Path]::GetDirectoryName($resolvedGitDir)
        if ([string]::IsNullOrEmpty($worktreesDir)) { return $null }
        $trimmedWorktreesDir = $worktreesDir.TrimEnd('\', '/')
        $parentName = [IO.Path]::GetFileName($trimmedWorktreesDir)
        if (-not [string]::Equals($parentName, 'worktrees', [StringComparison]::OrdinalIgnoreCase)) {
            return $null
        }
        if (-not [IO.File]::Exists((Join-Path $resolvedGitDir 'gitdir'))) { return $null }
        $mainGitDir = [IO.Path]::GetDirectoryName($trimmedWorktreesDir)
        if ([string]::IsNullOrEmpty($mainGitDir)) { return $null }
        if (-not [IO.Directory]::Exists($mainGitDir)) { return $null }
        return @{
            MainGitDir = $mainGitDir
            WorktreeGitDir = $resolvedGitDir
        }
    } catch {
        return $null
    }
}

function Invoke-TriWorktreePrune {
    param([string]$MainGitDir)
    if ([string]::IsNullOrWhiteSpace($MainGitDir) -or -not [IO.Directory]::Exists($MainGitDir)) { return }
    $gitCommand = Get-Command git -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $gitCommand) { return }
    $prevEap = $ErrorActionPreference
    try {
        $ErrorActionPreference = 'Continue'
        & $gitCommand.Source --git-dir $MainGitDir worktree prune 2>$null | Out-Null
        if ($LASTEXITCODE -ne 0) {
            Write-Warning "Removed the worktree, but 'git worktree prune' failed with exit code $LASTEXITCODE."
        }
    } catch {
        Write-Warning "Removed the worktree, but 'git worktree prune' failed: $($_.Exception.Message)"
    } finally {
        $ErrorActionPreference = $prevEap
    }
}

function Move-TriWorktree {
    param(
        [Parameter(Mandatory=$true)][string]$MainGitDir,
        [Parameter(Mandatory=$true)][string]$SourcePath,
        [Parameter(Mandatory=$true)][string]$DestinationPath
    )
    $gitCommand = Get-Command git -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $gitCommand) { return $false }
    $prevEap = $ErrorActionPreference
    try {
        $ErrorActionPreference = 'Continue'
        & $gitCommand.Source --git-dir $MainGitDir worktree move -- $SourcePath $DestinationPath 2>$null | Out-Null
        return ($LASTEXITCODE -eq 0 -and [IO.Directory]::Exists($DestinationPath) -and -not [IO.Directory]::Exists($SourcePath))
    } catch {
        return $false
    } finally {
        $ErrorActionPreference = $prevEap
    }
}

function Repair-TriWorktree {
    param(
        [Parameter(Mandatory=$true)][string]$MainGitDir,
        [Parameter(Mandatory=$true)][string]$WorktreePath,
        [string]$WorktreeGitDir
    )
    if (-not [string]::IsNullOrWhiteSpace($WorktreeGitDir)) {
        $dotGit = Join-Path $WorktreePath '.git'
        if ([IO.File]::Exists($dotGit)) {
            try {
                $origAttrs = [IO.File]::GetAttributes($dotGit)
                $clearMask = [IO.FileAttributes]::Hidden -bor [IO.FileAttributes]::ReadOnly
                if (($origAttrs -band $clearMask) -ne 0) {
                    [IO.File]::SetAttributes($dotGit, ($origAttrs -band (-bnot $clearMask)))
                }
                $gitDirLine = "gitdir: $($WorktreeGitDir.Replace('\', '/'))`n"
                [IO.File]::WriteAllText($dotGit, $gitDirLine, (New-Object Text.UTF8Encoding($false)))
                if (($origAttrs -band [IO.FileAttributes]::Hidden) -ne 0) {
                    [IO.File]::SetAttributes($dotGit, ([IO.File]::GetAttributes($dotGit) -bor [IO.FileAttributes]::Hidden))
                }
            } catch {
                Write-Warning "Moved the worktree, but could not update .git pointer: $($_.Exception.Message)"
            }
        }
    }
    $gitCommand = Get-Command git -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $gitCommand) { return }
    $prevEap = $ErrorActionPreference
    try {
        $ErrorActionPreference = 'Continue'
        & $gitCommand.Source --git-dir $MainGitDir worktree repair -- $WorktreePath 2>$null | Out-Null
        if ($LASTEXITCODE -ne 0) {
            Write-Warning "Moved the worktree, but 'git worktree repair' failed with exit code $LASTEXITCODE."
        }
    } catch {
        Write-Warning "Moved the worktree, but 'git worktree repair' failed: $($_.Exception.Message)"
    } finally {
        $ErrorActionPreference = $prevEap
    }
}

function Get-TriCloneDefaultName {
    param([Parameter(Mandatory=$true)][string]$CloneSource)
    if ($CloneSource -match '^(https?|ssh)://') {
        $uri = $null
        if ([Uri]::TryCreate($CloneSource, [UriKind]::Absolute, [ref]$uri)) {
            $pathPart = [Uri]::UnescapeDataString($uri.AbsolutePath).TrimEnd('/') -replace '\.git$',''
            $segments = @($pathPart -split '/' | Where-Object { $_ })
            if ($segments.Count -ge 2) {
                return ($segments[$segments.Count - 2] + '-' + $segments[$segments.Count - 1])
            }
            if ($segments.Count -eq 1) {
                return $segments[0]
            }
        }
    } elseif ($CloneSource -match '^[^/\\]+@[^:/\\]+:(.+)$') {
        $scpPath = $Matches[1].TrimEnd('/', '\') -replace '\.git$',''
        $segments = @($scpPath -split '[/\\]' | Where-Object { $_ })
        if ($segments.Count -ge 2) {
            return ($segments[$segments.Count - 2] + '-' + $segments[$segments.Count - 1])
        }
        if ($segments.Count -eq 1) {
            return $segments[0]
        }
    }
    $clean = $CloneSource.TrimEnd('/', '\') -replace '\.git$',''
    $parts = @($clean -split '[/\\:]' | Where-Object { $_ })
    if ($parts.Count -eq 0) { throw 'Cannot derive a project name from the repository path. Pass a name explicitly.' }
    return $parts[$parts.Count - 1]
}

function New-TriClone {
    param([string]$Repository, [string]$Name, [string]$Root)
    if ([string]::IsNullOrWhiteSpace($Repository) -or $Repository.StartsWith('-')) { throw 'Provide a Git URL or local repository path.' }
    if ($Repository -notmatch '^(?i:https?|ssh|git|file)://' -and $Repository -notmatch '^[^@\s]+@[^:\s]+:') {
        $Repository = Expand-TriHomePath $Repository
    }
    $cloneSource = $Repository
    $pullRequest = $null
    $prDefaultName = $null
    if ($Repository -match '^https://github\.com/([^/]+)/([^/]+)/pull/(\d+)(?:/(?:files|commits|checks|changes))?/?(?:\?[^#]*)?(?:#.*)?$') {
        $prOwner = $Matches[1]
        $prRepo = $Matches[2] -replace '\.git$',''
        $cloneSource = 'https://github.com/{0}/{1}.git' -f $prOwner, $prRepo
        $pullRequest = $Matches[3]
        $prDefaultName = '{0}-{1}-pr-{2}' -f $prOwner, $prRepo, $pullRequest
    }
    if ([string]::IsNullOrWhiteSpace($Name)) {
        if ($prDefaultName) {
            $Name = $prDefaultName
        } else {
            $Name = Get-TriCloneDefaultName -CloneSource $cloneSource
        }
    }
    $destination = Join-Path $Root (Get-TriDatedName $Name)
    if (Test-Path -LiteralPath $destination) { throw "Already exists: $destination" }
    [void][IO.Directory]::CreateDirectory($Root)
    Invoke-TriGit -Arguments @('clone', '--', $cloneSource, $destination)
    if ($pullRequest) {
        try {
            Invoke-TriGit -Arguments @('-C', $destination, 'fetch', 'origin', "refs/pull/$pullRequest/head")
            Invoke-TriGit -Arguments @('-C', $destination, 'checkout', '--detach', 'FETCH_HEAD')
        } catch {
            if ([IO.Directory]::Exists($destination)) {
                try {
                    Initialize-TriEngine
                    [TriV2.Engine]::DeleteDirectorySafe($destination)
                } catch {}
            }
            throw
        }
    }
    return Get-Item -LiteralPath $destination -Force
}

function New-TriWorktree {
    param([string]$Repository, [string]$Name, [string]$Root)
    if ([string]::IsNullOrWhiteSpace($Repository)) { $Repository = '.' }
    $Repository = Expand-TriHomePath $Repository
    $resolved = Resolve-Path -LiteralPath $Repository -ErrorAction Stop
    if ($resolved.Provider.Name -ne 'FileSystem') { throw 'The worktree source must be a filesystem directory.' }
    $sourcePath = $resolved.ProviderPath
    if (-not [IO.Directory]::Exists($sourcePath)) { throw 'The worktree source must be a directory.' }
    if ([string]::IsNullOrWhiteSpace($Name)) {
        $derivedName = ''
        $gitCommand = Get-Command git -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($gitCommand) {
            $prevEap = $ErrorActionPreference
            try {
                $ErrorActionPreference = 'Continue'
                $topLevelLines = @(& $gitCommand.Source -C $sourcePath rev-parse --show-toplevel 2>$null)
                $topLevel = if ($topLevelLines.Count -gt 0) { [string]$topLevelLines[0] } else { '' }
                if ($LASTEXITCODE -eq 0 -and -not [string]::IsNullOrWhiteSpace($topLevel)) {
                    $derivedName = Split-Path -Leaf ($topLevel.Trim().TrimEnd('/', '\'))
                }
            } catch {
                $derivedName = ''
            } finally {
                $ErrorActionPreference = $prevEap
            }
        }
        if ([string]::IsNullOrWhiteSpace($derivedName)) {
            $derivedName = Split-Path -Leaf $sourcePath
        }
        $Name = $derivedName
    }
    $destination = Join-Path $Root (Get-TriDatedName $Name)
    if (Test-Path -LiteralPath $destination) { throw "Already exists: $destination" }
    [void][IO.Directory]::CreateDirectory($Root)
    # Git itself validates the repository and HEAD; never hide a failed worktree operation.
    Invoke-TriGit -Arguments @('-C', $sourcePath, 'worktree', 'add', '--detach', '--', $destination, 'HEAD')
    return Get-Item -LiteralPath $destination -Force
}
