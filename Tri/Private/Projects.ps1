function Assert-TriDirectChild {
    param(
        [Parameter(Mandatory=$true)][string]$Root,
        [Parameter(Mandatory=$true)][string]$ChildPath
    )
    $resolvedRoot = [IO.Path]::GetFullPath($Root).TrimEnd('\', '/')
    $resolvedChild = [IO.Path]::GetFullPath($ChildPath).TrimEnd('\', '/')
    $parent = [IO.Path]::GetDirectoryName($resolvedChild)
    if ([string]::IsNullOrEmpty($parent)) { throw "Invalid project path: $ChildPath" }
    $resolvedParent = $parent.TrimEnd('\', '/')
    if (-not [string]::Equals($resolvedParent, $resolvedRoot, [StringComparison]::OrdinalIgnoreCase)) {
        throw "Project path must be a direct child of $resolvedRoot."
    }
}

function Get-TriCurrentRelativePath {
    param([Parameter(Mandatory=$true)][string]$DirectoryPath)
    $loc = Get-Location
    if ($loc.Provider.Name -ne 'FileSystem') { return $null }
    $cwd = [IO.Path]::GetFullPath($loc.ProviderPath).TrimEnd('\', '/')
    $target = [IO.Path]::GetFullPath($DirectoryPath).TrimEnd('\', '/')
    if ([string]::Equals($cwd, $target, [StringComparison]::OrdinalIgnoreCase)) {
        return ''
    }
    $prefix = $target + '\'
    if ($cwd.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) {
        return $cwd.Substring($prefix.Length)
    }
    return $null
}

function Get-TriProcessRelativePath {
    param([Parameter(Mandatory=$true)][string]$DirectoryPath)
    $cwd = [IO.Path]::GetFullPath([Environment]::CurrentDirectory).TrimEnd('\', '/')
    $target = [IO.Path]::GetFullPath($DirectoryPath).TrimEnd('\', '/')
    if ([string]::Equals($cwd, $target, [StringComparison]::OrdinalIgnoreCase)) {
        return ''
    }
    $prefix = $target + '\'
    if ($cwd.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) {
        return $cwd.Substring($prefix.Length)
    }
    return $null
}

function Get-TriProject {
    [CmdletBinding()]
    param([Parameter(Position=0)][string]$Query = '', [string]$Path)
    $root = Get-TriRoot $Path
    if (-not [IO.Directory]::Exists($root)) { return }
    Initialize-TriEngine
    $visits = Read-TriVisits -Root $root
    $items = [TriV1.Engine]::LoadItems($root, $visits)
    foreach ($match in [TriV1.Engine]::Rank($items, $Query)) {
        [pscustomobject]@{
            Name = $match.Item.Name
            Path = $match.Item.Path
            LastUsed = $match.Item.LastUsed.ToLocalTime()
            Score = [math]::Round($match.Score, 3)
        }
    }
}

function New-TriProject {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true,Position=0)][string]$Name, [string]$Path)
    $root = Get-TriRoot $Path
    $directoryName = Get-TriDatedName $Name
    $destination = Join-Path $root $directoryName
    if ([IO.File]::Exists($destination) -or [IO.Directory]::Exists($destination)) { throw "Already exists: $destination. Use tri cd to enter it." }
    [void][IO.Directory]::CreateDirectory($root)
    # New-Item refuses an existing directory, including a concurrent creator.
    New-Item -ItemType Directory -Path ([WildcardPattern]::Escape($root)) -Name $directoryName -ErrorAction Stop
}

function Enter-TriProject {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true,Position=0)][string]$Name, [string]$Path)
    $root = Get-TriRoot $Path
    $safeName = ConvertTo-TriName $Name -PreserveSpaces
    $destination = Join-Path $root $safeName
    if (-not [IO.Directory]::Exists($destination)) { throw "Project does not exist: $destination" }
    Set-Location -LiteralPath $destination -ErrorAction Stop
    try { Save-TriVisit $root $safeName } catch { Write-Warning "Entered the project, but could not save its recent-use time: $($_.Exception.Message)" }
}

function Remove-TriProject {
    [CmdletBinding(SupportsShouldProcess=$true)]
    param(
        [Parameter(Mandatory=$true,Position=0)][string]$Name,
        [string]$Path
    )
    $root = Get-TriRoot $Path
    $safeName = ConvertTo-TriName $Name -PreserveSpaces
    $destination = Join-Path $root $safeName
    Assert-TriDirectChild -Root $root -ChildPath $destination
    if (-not [IO.Directory]::Exists($destination)) { throw "Project does not exist: $destination" }
    if (-not $PSCmdlet.ShouldProcess($destination, 'Remove project directory')) { return }

    $relCwd = Get-TriCurrentRelativePath -DirectoryPath $destination
    if ($null -ne $relCwd) {
        Set-Location -LiteralPath $root -ErrorAction Stop
    }
    $procRelCwd = Get-TriProcessRelativePath -DirectoryPath $destination
    if ($null -ne $procRelCwd) {
        [Environment]::CurrentDirectory = $root
    }

    $wtInfo = Get-TriWorktreeGitDir -ProjectPath $destination

    Initialize-TriEngine
    [TriV1.Engine]::DeleteDirectorySafe($destination)

    if ($wtInfo) {
        Invoke-TriWorktreePrune -MainGitDir $wtInfo.MainGitDir
    }

    try {
        Remove-TriVisit -Root $root -Name $safeName
    } catch {
        Write-Warning "Removed the project, but could not update recent-use metadata: $($_.Exception.Message)"
    }
}

function Rename-TriProject {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true,Position=0)][string]$Name,
        [Parameter(Mandatory=$true,Position=1)][string]$NewName,
        [string]$Path
    )
    $root = Get-TriRoot $Path
    $oldSafe = ConvertTo-TriName $Name -PreserveSpaces
    $source = Join-Path $root $oldSafe
    Assert-TriDirectChild -Root $root -ChildPath $source
    if (-not [IO.Directory]::Exists($source)) { throw "Project does not exist: $source" }

    $safeNew = ConvertTo-TriName $NewName
    if ($safeNew -match '^\d{4}-\d{2}-\d{2}-$') {
        throw 'Provide a project name after the date prefix.'
    }
    if (($safeNew -replace '^\d{4}-\d{2}-\d{2}-','').Length -gt 120) {
        throw 'Use a project name of at most 120 characters, excluding the date prefix.'
    }
    if ($safeNew -match '^\d{4}-\d{2}-\d{2}-.+') {
        $newDirName = $safeNew
    } elseif ($oldSafe -match '^(\d{4}-\d{2}-\d{2}-)') {
        $newDirName = $Matches[1] + $safeNew
    } else {
        $newDirName = Get-TriDatedName $safeNew
    }

    $destination = Join-Path $root $newDirName
    Assert-TriDirectChild -Root $root -ChildPath $destination

    $isCaseOnly = $false
    if ($oldSafe -eq $newDirName) {
        if ($oldSafe -ceq $newDirName) { throw 'New name must be different.' }
        $isCaseOnly = $true
    } elseif ([IO.File]::Exists($destination) -or [IO.Directory]::Exists($destination)) {
        throw "Already exists: $destination"
    }

    $relCwd = Get-TriCurrentRelativePath -DirectoryPath $source
    $originalPsCwd = if ($null -ne $relCwd) { (Get-Location).ProviderPath } else { $null }
    $procRelCwd = Get-TriProcessRelativePath -DirectoryPath $source
    $originalProcCwd = if ($null -ne $procRelCwd) { [Environment]::CurrentDirectory } else { $null }

    if ($null -ne $relCwd) { Set-Location -LiteralPath $root -ErrorAction Stop }
    if ($null -ne $procRelCwd) { [Environment]::CurrentDirectory = $root }

    $wtInfo = Get-TriWorktreeGitDir -ProjectPath $source
    $needsRepair = $false
    try {
        if ($isCaseOnly) {
            $tempPath = Join-Path $root ('.tri.rename.' + [guid]::NewGuid().ToString('N'))
            [IO.Directory]::Move($source, $tempPath)
            try {
                [IO.Directory]::Move($tempPath, $destination)
            } catch {
                try { [IO.Directory]::Move($tempPath, $source) } catch {}
                throw
            }
            if ($wtInfo) { $needsRepair = $true }
        } else {
            $movedByGit = $false
            if ($wtInfo) {
                $movedByGit = Move-TriWorktree -MainGitDir $wtInfo.MainGitDir -SourcePath $source -DestinationPath $destination
            }
            if (-not $movedByGit) {
                if (-not [IO.Directory]::Exists($source)) {
                    throw "Failed to rename worktree from $source to $destination."
                }
                [IO.Directory]::Move($source, $destination)
                if ($wtInfo) { $needsRepair = $true }
            }
        }
    } catch {
        if ($null -ne $originalPsCwd -and [IO.Directory]::Exists($originalPsCwd)) {
            try { Set-Location -LiteralPath $originalPsCwd } catch {}
        }
        if ($null -ne $originalProcCwd -and [IO.Directory]::Exists($originalProcCwd)) {
            try { [Environment]::CurrentDirectory = $originalProcCwd } catch {}
        }
        throw
    }

    if ($needsRepair) {
        Repair-TriWorktree -MainGitDir $wtInfo.MainGitDir -WorktreePath $destination -WorktreeGitDir $wtInfo.WorktreeGitDir
    }

    if ($null -ne $relCwd) {
        $updatedPsCwd = if ($relCwd) { Join-Path $destination $relCwd } else { $destination }
        Set-Location -LiteralPath $updatedPsCwd -ErrorAction Stop
    }
    if ($null -ne $procRelCwd) {
        $updatedProcCwd = if ($procRelCwd) { Join-Path $destination $procRelCwd } else { $destination }
        [Environment]::CurrentDirectory = $updatedProcCwd
    }

    try {
        Rename-TriVisit -Root $root -OldName $oldSafe -NewName $newDirName
    } catch {
        Write-Warning "Renamed the project, but could not update recent-use metadata: $($_.Exception.Message)"
    }
    return Get-Item -LiteralPath $destination -Force
}

function Move-TriProject {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true,Position=0)][string]$Name,
        [string]$NewName,
        [string]$Destination,
        [string]$Path
    )
    $root = Get-TriRoot $Path
    $safeName = ConvertTo-TriName $Name -PreserveSpaces
    $source = Join-Path $root $safeName
    Assert-TriDirectChild -Root $root -ChildPath $source
    if (-not [IO.Directory]::Exists($source)) { throw "Project does not exist: $source" }

    $targetPath = $null
    if (-not [string]::IsNullOrWhiteSpace($NewName)) {
        $trimmedNew = $NewName.Trim()
        if ($trimmedNew -eq '~' -or $trimmedNew.StartsWith('~/') -or $trimmedNew.StartsWith('~\') -or [IO.Path]::IsPathRooted($trimmedNew)) {
            $expandedNewName = $trimmedNew
            if ($expandedNewName -eq '~') { $expandedNewName = $HOME }
            elseif ($expandedNewName.StartsWith('~/') -or $expandedNewName.StartsWith('~\')) {
                $expandedNewName = Join-Path $HOME $expandedNewName.Substring(2)
            }
            if ($expandedNewName -notmatch '^([A-Za-z]:[\\/]|\\\\[^\\]+\\[^\\]+)') {
                throw 'Use a full path (such as D:\projects\name) or a project name.'
            }
            $provider = $null
            $drive = $null
            $resolvedTarget = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($expandedNewName, [ref]$provider, [ref]$drive)
            if ($provider.Name -ne 'FileSystem') { throw 'The graduate destination must be a filesystem directory.' }
            $targetPath = [IO.Path]::GetFullPath($resolvedTarget).TrimEnd('\', '/')
            if ($targetPath -match '^[a-zA-Z]:$' -or [string]::IsNullOrEmpty([IO.Path]::GetDirectoryName($targetPath))) {
                throw 'Invalid destination path.'
            }
            $leafName = [IO.Path]::GetFileName($targetPath)
            [void](ConvertTo-TriName $leafName -PreserveSpaces)
        } else {
            $gradRoot = Get-TriGraduateRoot -Destination $Destination -Root $root
            $targetName = ConvertTo-TriName $trimmedNew
            if ($targetName.Length -gt 120) { throw 'Use a project name of at most 120 characters.' }
            $targetPath = Join-Path $gradRoot $targetName
        }
    } else {
        $gradRoot = Get-TriGraduateRoot -Destination $Destination -Root $root
        $slug = $safeName -replace '^\d{4}-\d{2}-\d{2}-', ''
        if ([string]::IsNullOrWhiteSpace($slug)) { $slug = $safeName }
        $targetName = ConvertTo-TriName $slug
        if ($targetName.Length -gt 120) { throw 'Use a project name of at most 120 characters.' }
        $targetPath = Join-Path $gradRoot $targetName
    }

    $normSource = [IO.Path]::GetFullPath($source).TrimEnd('\', '/')
    $normTarget = [IO.Path]::GetFullPath($targetPath).TrimEnd('\', '/')
    if ([IO.File]::Exists($normTarget) -or [IO.Directory]::Exists($normTarget)) {
        throw "Already exists: $normTarget"
    }
    if ([string]::Equals($normTarget, $normSource, [StringComparison]::OrdinalIgnoreCase) -or
        $normTarget.StartsWith($normSource + '\', [StringComparison]::OrdinalIgnoreCase)) {
        throw "Cannot move a project into itself: $normTarget"
    }

    $targetParent = [IO.Path]::GetDirectoryName($normTarget)
    if ([string]::IsNullOrEmpty($targetParent)) { throw 'Invalid destination path.' }
    if ([IO.File]::Exists($targetParent)) { throw "Destination parent is a file: $targetParent" }
    [void][IO.Directory]::CreateDirectory($targetParent)

    $relCwd = Get-TriCurrentRelativePath -DirectoryPath $source
    $originalPsCwd = if ($null -ne $relCwd) { (Get-Location).ProviderPath } else { $null }
    $procRelCwd = Get-TriProcessRelativePath -DirectoryPath $source
    $originalProcCwd = if ($null -ne $procRelCwd) { [Environment]::CurrentDirectory } else { $null }

    if ($null -ne $relCwd) { Set-Location -LiteralPath $root -ErrorAction Stop }
    if ($null -ne $procRelCwd) { [Environment]::CurrentDirectory = $root }

    $wtInfo = Get-TriWorktreeGitDir -ProjectPath $source
    $needsRepair = $false
    try {
        $movedByGit = $false
        if ($wtInfo) {
            $movedByGit = Move-TriWorktree -MainGitDir $wtInfo.MainGitDir -SourcePath $source -DestinationPath $normTarget
        }
        if (-not $movedByGit) {
            if (-not [IO.Directory]::Exists($source)) {
                throw "Failed to move worktree from $source to $normTarget."
            }
            Initialize-TriEngine
            [TriV1.Engine]::MoveDirectorySafe($source, $normTarget)
            if ($wtInfo) { $needsRepair = $true }
        }
    } catch {
        if ($null -ne $originalPsCwd -and [IO.Directory]::Exists($originalPsCwd)) {
            try { Set-Location -LiteralPath $originalPsCwd } catch {}
        }
        if ($null -ne $originalProcCwd -and [IO.Directory]::Exists($originalProcCwd)) {
            try { [Environment]::CurrentDirectory = $originalProcCwd } catch {}
        }
        throw
    }

    if ($needsRepair) {
        Repair-TriWorktree -MainGitDir $wtInfo.MainGitDir -WorktreePath $normTarget -WorktreeGitDir $wtInfo.WorktreeGitDir
    }

    if ($null -ne $relCwd) {
        $updatedPsCwd = if ($relCwd) { Join-Path $normTarget $relCwd } else { $normTarget }
        Set-Location -LiteralPath $updatedPsCwd -ErrorAction Stop
    }
    if ($null -ne $procRelCwd) {
        $updatedProcCwd = if ($procRelCwd) { Join-Path $normTarget $procRelCwd } else { $normTarget }
        [Environment]::CurrentDirectory = $updatedProcCwd
    }

    try {
        Remove-TriVisit -Root $root -Name $safeName
    } catch {
        Write-Warning "Graduated the project, but could not update recent-use metadata: $($_.Exception.Message)"
    }
    return Get-Item -LiteralPath $normTarget -Force
}

function Import-TriProject {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true,Position=0)][string]$SourcePath,
        [string]$Name,
        [string]$Path
    )
    $root = Get-TriRoot $Path
    $expandedSource = $SourcePath.Trim()
    if ($expandedSource -eq '~') { $expandedSource = $HOME }
    elseif ($expandedSource.StartsWith('~/') -or $expandedSource.StartsWith('~\')) {
        $expandedSource = Join-Path $HOME $expandedSource.Substring(2)
    }
    $resolvedSource = Resolve-Path -LiteralPath $expandedSource -ErrorAction Stop
    if ($resolvedSource.Provider.Name -ne 'FileSystem') { throw 'The source path must be a filesystem directory.' }
    $sourceFull = [IO.Path]::GetFullPath($resolvedSource.ProviderPath).TrimEnd('\', '/')
    if (-not [IO.Directory]::Exists($sourceFull)) { throw "Source directory does not exist: $sourceFull" }
    if ($sourceFull -match '^[a-zA-Z]:$' -or [string]::IsNullOrEmpty([IO.Path]::GetDirectoryName($sourceFull))) {
        throw "Cannot migrate a drive or share root: $SourcePath"
    }

    $normRoot = [IO.Path]::GetFullPath($root).TrimEnd('\', '/')
    if ([string]::Equals($sourceFull, $normRoot, [StringComparison]::OrdinalIgnoreCase)) {
        throw "Cannot migrate the project root into itself: $sourceFull"
    }
    if ($normRoot.StartsWith($sourceFull + '\', [StringComparison]::OrdinalIgnoreCase)) {
        throw "Cannot migrate an ancestor of the project root: $sourceFull"
    }
    $sourceParent = [IO.Path]::GetDirectoryName($sourceFull)
    if (-not [string]::IsNullOrEmpty($sourceParent)) {
        $normSourceParent = $sourceParent.TrimEnd('\', '/')
        if ([string]::Equals($normSourceParent, $normRoot, [StringComparison]::OrdinalIgnoreCase)) {
            throw "Directory is already inside the project root: $sourceFull"
        }
    }

    $rawName = if ([string]::IsNullOrWhiteSpace($Name)) { Split-Path -Leaf $sourceFull } else { $Name }
    $safe = ConvertTo-TriName $rawName
    if ($safe -match '^\d{4}-\d{2}-\d{2}-$') {
        throw 'Provide a project name after the date prefix.'
    }
    if (($safe -replace '^\d{4}-\d{2}-\d{2}-', '').Length -gt 120) {
        throw 'Use a project name of at most 120 characters, excluding the date prefix.'
    }
    if ($safe -match '^\d{4}-\d{2}-\d{2}-.+') {
        $targetDirName = $safe
    } else {
        $sourceInfo = New-Object IO.DirectoryInfo($sourceFull)
        $dirDate = $sourceInfo.LastWriteTime.ToString('yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture)
        $targetDirName = '{0}-{1}' -f $dirDate, $safe
    }

    $destination = Join-Path $root $targetDirName
    Assert-TriDirectChild -Root $root -ChildPath $destination
    if ([IO.File]::Exists($destination) -or [IO.Directory]::Exists($destination)) {
        throw "Already exists: $destination"
    }
    [void][IO.Directory]::CreateDirectory($root)

    $relCwd = Get-TriCurrentRelativePath -DirectoryPath $sourceFull
    $originalPsCwd = if ($null -ne $relCwd) { (Get-Location).ProviderPath } else { $null }
    $procRelCwd = Get-TriProcessRelativePath -DirectoryPath $sourceFull
    $originalProcCwd = if ($null -ne $procRelCwd) { [Environment]::CurrentDirectory } else { $null }

    if ($null -ne $relCwd) { Set-Location -LiteralPath $root -ErrorAction Stop }
    if ($null -ne $procRelCwd) { [Environment]::CurrentDirectory = $root }

    $wtInfo = Get-TriWorktreeGitDir -ProjectPath $sourceFull
    $needsRepair = $false
    try {
        $movedByGit = $false
        if ($wtInfo) {
            $movedByGit = Move-TriWorktree -MainGitDir $wtInfo.MainGitDir -SourcePath $sourceFull -DestinationPath $destination
        }
        if (-not $movedByGit) {
            if (-not [IO.Directory]::Exists($sourceFull)) {
                throw "Failed to move worktree from $sourceFull to $destination."
            }
            Initialize-TriEngine
            [TriV1.Engine]::MoveDirectorySafe($sourceFull, $destination)
            if ($wtInfo) { $needsRepair = $true }
        }
    } catch {
        if ($null -ne $originalPsCwd -and [IO.Directory]::Exists($originalPsCwd)) {
            try { Set-Location -LiteralPath $originalPsCwd } catch {}
        }
        if ($null -ne $originalProcCwd -and [IO.Directory]::Exists($originalProcCwd)) {
            try { [Environment]::CurrentDirectory = $originalProcCwd } catch {}
        }
        throw
    }

    if ($needsRepair) {
        Repair-TriWorktree -MainGitDir $wtInfo.MainGitDir -WorktreePath $destination -WorktreeGitDir $wtInfo.WorktreeGitDir
    }

    if ($null -ne $relCwd) {
        $updatedPsCwd = if ($relCwd) { Join-Path $destination $relCwd } else { $destination }
        Set-Location -LiteralPath $updatedPsCwd -ErrorAction Stop
    }
    if ($null -ne $procRelCwd) {
        $updatedProcCwd = if ($procRelCwd) { Join-Path $destination $procRelCwd } else { $destination }
        [Environment]::CurrentDirectory = $updatedProcCwd
    }

    return Get-Item -LiteralPath $destination -Force
}

function Select-TriProject {
    param(
        [string]$Query,
        [string]$Root,
        [switch]$NonInteractive,
        [switch]$ExistingOnly,
        [string]$StatusMessage = '',
        [string]$GraduateRoot = ''
    )
    $queryText = if ($null -ne $Query) { $Query } else { '' }
    $statusText = if ($null -ne $StatusMessage) { $StatusMessage } else { '' }
    if ($NonInteractive) {
        $matches = @(Get-TriProject -Query $queryText -Path $Root)
        $normalizedQuery = [regex]::Replace($queryText.Trim(), '\s+', '-')
        $exactFull = @($matches | Where-Object {
            $_.Name -eq $queryText -or $_.Name -eq $normalizedQuery
        })
        if ($exactFull.Count -eq 1) { return [pscustomobject]@{ Action = 'Open'; Value = $exactFull[0].Name; Values = $null; Target = $null; Query = $queryText } }
        $exactSlug = @($matches | Where-Object {
            $stripped = $_.Name -replace '^\d{4}-\d{2}-\d{2}-',''
            $stripped -eq $queryText -or $stripped -eq $normalizedQuery
        })
        if ($exactSlug.Count -eq 1) { return [pscustomobject]@{ Action = 'Open'; Value = $exactSlug[0].Name; Values = $null; Target = $null; Query = $queryText } }
        if ($matches.Count -eq 1) { return [pscustomobject]@{ Action = 'Open'; Value = $matches[0].Name; Values = $null; Target = $null; Query = $queryText } }
        if ($matches.Count -gt 1) { throw 'More than one project matches. Use a full directory name, tri list, or the interactive selector.' }
        throw 'No matching project. Use tri new <name> to create one.'
    }
    if ([Console]::IsInputRedirected -or [Console]::IsOutputRedirected -or $Host.Name -eq 'Windows PowerShell ISE Host') {
        throw 'Open tri in a PowerShell terminal for interactive selection. For scripts, use tri list, tri new, or tri cd <name> -NonInteractive.'
    }
    Initialize-TriEngine
    [TriV1.Item[]]$items = @()
    if ([IO.Directory]::Exists($Root)) {
        $visits = Read-TriVisits -Root $Root
        $items = [TriV1.Engine]::LoadItems($Root, $visits)
    }
    $gradRootText = if (-not [string]::IsNullOrWhiteSpace($GraduateRoot)) { $GraduateRoot } else { Get-TriGraduateRoot -Root $Root }
    return [TriV1.Engine]::Pick($items, $queryText, $Root, (-not $ExistingOnly), $statusText, $gradRootText)
}
