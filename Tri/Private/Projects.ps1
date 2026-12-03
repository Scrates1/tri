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

function Invoke-TriDirectoryRelocation {
    param(
        [Parameter(Mandatory=$true)][string]$SourcePath,
        [Parameter(Mandatory=$true)][string]$DestinationPath,
        [Parameter(Mandatory=$true)][string]$EscapePath,
        [switch]$CaseOnly,
        [switch]$SameVolumeOnly
    )
    $relCwd = Get-TriCurrentRelativePath -DirectoryPath $SourcePath
    $originalPsCwd = if ($null -ne $relCwd) { (Get-Location).ProviderPath } else { $null }
    $procRelCwd = Get-TriProcessRelativePath -DirectoryPath $SourcePath
    $originalProcCwd = if ($null -ne $procRelCwd) { [Environment]::CurrentDirectory } else { $null }

    if ($null -ne $relCwd) { Set-Location -LiteralPath $EscapePath -ErrorAction Stop }
    if ($null -ne $procRelCwd) { [Environment]::CurrentDirectory = $EscapePath }

    $wtInfo = Get-TriWorktreeGitDir -ProjectPath $SourcePath
    $needsRepair = $false
    try {
        if ($CaseOnly) {
            $tempPath = Join-Path $EscapePath ('.tri.rename.' + [guid]::NewGuid().ToString('N'))
            [IO.Directory]::Move($SourcePath, $tempPath)
            try {
                [IO.Directory]::Move($tempPath, $DestinationPath)
            } catch {
                try { [IO.Directory]::Move($tempPath, $SourcePath) } catch {}
                throw
            }
            if ($wtInfo) { $needsRepair = $true }
        } else {
            $movedByGit = $false
            if ($wtInfo) {
                $movedByGit = Move-TriWorktree -MainGitDir $wtInfo.MainGitDir -SourcePath $SourcePath -DestinationPath $DestinationPath
            }
            if (-not $movedByGit) {
                if (-not [IO.Directory]::Exists($SourcePath)) {
                    throw "Failed to move worktree from $SourcePath to $DestinationPath."
                }
                if ($SameVolumeOnly) {
                    [IO.Directory]::Move($SourcePath, $DestinationPath)
                } else {
                    Initialize-TriEngine
                    [TriV2.Engine]::MoveDirectorySafe($SourcePath, $DestinationPath)
                }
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
        Repair-TriWorktree -MainGitDir $wtInfo.MainGitDir -WorktreePath $DestinationPath -WorktreeGitDir $wtInfo.WorktreeGitDir
    }

    if ($null -ne $relCwd) {
        $updatedPsCwd = if ($relCwd) { Join-Path $DestinationPath $relCwd } else { $DestinationPath }
        Set-Location -LiteralPath $updatedPsCwd -ErrorAction Stop
    }
    if ($null -ne $procRelCwd) {
        $updatedProcCwd = if ($procRelCwd) { Join-Path $DestinationPath $procRelCwd } else { $DestinationPath }
        [Environment]::CurrentDirectory = $updatedProcCwd
    }
}

function Resolve-TriTargetName {
    param(
        [Parameter(Mandatory=$true)][AllowEmptyString()][string]$Query,
        [Parameter(Mandatory=$true)][string]$Root,
        [string]$NotFoundMessage = ''
    )
    $trimmed = if ($null -ne $Query) { $Query.Trim() } else { '' }
    if ([string]::IsNullOrWhiteSpace($trimmed)) {
        if (-not [string]::IsNullOrWhiteSpace($NotFoundMessage)) { throw $NotFoundMessage }
        throw "Project does not exist: $Query"
    }
    $normalizedQuery = ($trimmed -replace '\s+', '-')
    $matches = @(Get-TriProject -Query $trimmed -Path $Root)

    $exactFull = @($matches | Where-Object {
        $candNorm = ($_.Name -replace '\s+', '-')
        $_.Name -eq $trimmed -or $candNorm -eq $normalizedQuery
    })
    if ($exactFull.Count -eq 1) { return $exactFull[0].Name }
    if ($exactFull.Count -gt 1) {
        $exactFullRaw = @($exactFull | Where-Object { $_.Name -eq $trimmed })
        if ($exactFullRaw.Count -eq 1) { return $exactFullRaw[0].Name }
        $sample = ($exactFull | Select-Object -First 5 | ForEach-Object { $_.Name }) -join ', '
        throw "More than one project matches '$trimmed' ($($exactFull.Count) candidates): $sample. Use a full directory name or tri list."
    }

    $exactSlug = @($matches | Where-Object {
        $stripped = $_.Name -replace '^\d{4}-\d{2}-\d{2}-', ''
        $slugNorm = ($stripped -replace '\s+', '-')
        $stripped -eq $trimmed -or $slugNorm -eq $normalizedQuery
    })
    if ($exactSlug.Count -eq 1) { return $exactSlug[0].Name }
    if ($exactSlug.Count -gt 1) {
        $exactSlugRaw = @($exactSlug | Where-Object { ($_.Name -replace '^\d{4}-\d{2}-\d{2}-', '') -eq $trimmed })
        if ($exactSlugRaw.Count -eq 1) { return $exactSlugRaw[0].Name }
        $sample = ($exactSlug | Select-Object -First 5 | ForEach-Object { $_.Name }) -join ', '
        throw "More than one project matches '$trimmed' ($($exactSlug.Count) candidates): $sample. Use a full directory name or tri list."
    }

    if ($matches.Count -eq 1) { return $matches[0].Name }
    if ($matches.Count -gt 1) {
        $sample = ($matches | Select-Object -First 5 | ForEach-Object { $_.Name }) -join ', '
        throw "More than one project matches '$trimmed' ($($matches.Count) candidates): $sample. Use a full directory name or tri list."
    }
    if (-not [string]::IsNullOrWhiteSpace($NotFoundMessage)) { throw $NotFoundMessage }
    throw "Project does not exist: $trimmed"
}

function Get-TriProject {
<#
.SYNOPSIS
    List and fuzzy-rank experiment project directories.
.EXAMPLE
    Get-TriProject redis
#>
    [CmdletBinding()]
    param([Parameter(Position=0)][string]$Query = '', [string]$Path)
    $root = Get-TriRoot $Path
    if (-not [IO.Directory]::Exists($root)) { return }
    Initialize-TriEngine
    $visits = Read-TriVisits -Root $root
    $items = [TriV2.Engine]::LoadItems($root, $visits, $false)
    foreach ($match in [TriV2.Engine]::Rank($items, $Query)) {
        [pscustomobject]@{
            Name = $match.Item.Name
            Path = $match.Item.Path
            LastUsed = $match.Item.LastUsed.ToLocalTime()
            Score = [math]::Round($match.Score, 3)
        }
    }
}

function New-TriProject {
<#
.SYNOPSIS
    Create a new dated experiment project directory.
.EXAMPLE
    New-TriProject -Name 'api-gateway-poc'
#>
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
<#
.SYNOPSIS
    Change the current directory into an experiment project and record its visit time.
.EXAMPLE
    Enter-TriProject -Name '2026-01-01-api-gateway-poc'
#>
    [CmdletBinding()]
    param([Parameter(Mandatory=$true,Position=0)][string]$Name, [string]$Path)
    $root = Get-TriRoot $Path
    $safeName = ConvertTo-TriName $Name -PreserveSpaces
    $destination = Join-Path $root $safeName
    if (-not [IO.Directory]::Exists($destination)) { throw "Project does not exist: $destination" }
    Set-Location -LiteralPath $destination -ErrorAction Stop
    [Environment]::CurrentDirectory = (Get-Location -PSProvider FileSystem).ProviderPath
    try { Save-TriVisit $root $safeName } catch { Write-Warning "Entered the project, but could not save its recent-use time: $($_.Exception.Message)" }
}

function Remove-TriProject {
<#
.SYNOPSIS
    Safely delete an experiment project directory and remove its visit metadata.
.EXAMPLE
    Remove-TriProject -Name '2026-01-01-old-idea' -Confirm:$false
#>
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
    [TriV2.Engine]::DeleteDirectorySafe($destination)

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
<#
.SYNOPSIS
    Rename an experiment project directory while preserving its date prefix and visit metadata.
.EXAMPLE
    Rename-TriProject -Name '2026-01-01-old-idea' -NewName 'new-idea'
#>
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

    $diskOldName = $oldSafe
    $parentInfo = New-Object IO.DirectoryInfo($root)
    foreach ($dirInfo in $parentInfo.EnumerateDirectories()) {
        if ([string]::Equals($dirInfo.Name, $oldSafe, [StringComparison]::OrdinalIgnoreCase)) {
            $diskOldName = $dirInfo.Name
            break
        }
    }
    $source = Join-Path $root $diskOldName

    Initialize-TriEngine
    $items = [TriV2.Engine]::LoadItems($root, $null, $false)
    $newDirName = ''
    $valErr = ''
    if (-not [TriV2.ProjectValidator]::ValidateRenameTarget($NewName, $diskOldName, $items, [ref]$newDirName, [ref]$valErr)) {
        throw $valErr
    }

    $destination = Join-Path $root $newDirName
    Assert-TriDirectChild -Root $root -ChildPath $destination

    $isCaseOnly = [string]::Equals($diskOldName, $newDirName, [StringComparison]::OrdinalIgnoreCase)
    if (-not $isCaseOnly -and ([IO.File]::Exists($destination) -or [IO.Directory]::Exists($destination))) {
        throw "Already exists: $destination"
    }

    Invoke-TriDirectoryRelocation -SourcePath $source -DestinationPath $destination -EscapePath $root -CaseOnly:$isCaseOnly -SameVolumeOnly

    try {
        Rename-TriVisit -Root $root -OldName $diskOldName -NewName $newDirName
    } catch {
        Write-Warning "Renamed the project, but could not update recent-use metadata: $($_.Exception.Message)"
    }
    return Get-Item -LiteralPath $destination -Force
}

function Move-TriProject {
<#
.SYNOPSIS
    Graduate an experiment project out of the tries root into a permanent directory.
.EXAMPLE
    Move-TriProject -Name '2026-01-01-api-poc' -Destination 'D:\projects'
#>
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

    $gradRoot = Get-TriGraduateRoot -Destination $Destination -Root $root
    if (-not [string]::IsNullOrWhiteSpace($NewName)) {
        $targetInput = $NewName
    } else {
        $slug = $safeName -replace '^\d{4}-\d{2}-\d{2}-', ''
        if ([string]::IsNullOrWhiteSpace($slug)) { $slug = $safeName }
        $targetInput = $slug
    }

    Initialize-TriEngine
    $resolvedTarget = ''
    $err = ''
    if (-not [TriV2.ProjectValidator]::ValidateGraduateTarget($targetInput, $gradRoot, $source, $HOME, [ref]$resolvedTarget, [ref]$err)) {
        throw $err
    }

    if ([IO.Path]::IsPathRooted($resolvedTarget)) {
        $normTarget = [IO.Path]::GetFullPath($resolvedTarget).TrimEnd('\', '/')
    } else {
        $normTarget = [IO.Path]::GetFullPath((Join-Path $gradRoot $resolvedTarget)).TrimEnd('\', '/')
    }
    if ([IO.File]::Exists($normTarget) -or [IO.Directory]::Exists($normTarget)) {
        throw "Already exists: $normTarget"
    }

    $targetParent = [IO.Path]::GetDirectoryName($normTarget)
    if ([string]::IsNullOrEmpty($targetParent)) { throw 'Invalid destination path.' }
    if ([IO.File]::Exists($targetParent)) { throw "Destination parent is a file: $targetParent" }
    [void][IO.Directory]::CreateDirectory($targetParent)

    Invoke-TriDirectoryRelocation -SourcePath $source -DestinationPath $normTarget -EscapePath $root

    try {
        Remove-TriVisit -Root $root -Name $safeName
    } catch {
        Write-Warning "Graduated the project, but could not update recent-use metadata: $($_.Exception.Message)"
    }
    return Get-Item -LiteralPath $normTarget -Force
}

function Import-TriProject {
<#
.SYNOPSIS
    Migrate an existing external directory into the tries root with a date prefix.
.EXAMPLE
    Import-TriProject -SourcePath '.\legacy-tool' -Name 'legacy-tool'
#>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true,Position=0)][string]$SourcePath,
        [string]$Name,
        [string]$Path
    )
    $root = Get-TriRoot $Path
    $expandedSource = Expand-TriHomePath $SourcePath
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
    if ($safe -match '^\d{4}-\d{2}-\d{2}-') {
        $targetDirName = Get-TriDatedName $safe
    } else {
        $sourceInfo = New-Object IO.DirectoryInfo($sourceFull)
        $dirDate = $sourceInfo.LastWriteTime.ToString('yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture)
        $targetDirName = Get-TriDatedName ('{0}-{1}' -f $dirDate, $safe)
    }

    $destination = Join-Path $root $targetDirName
    Assert-TriDirectChild -Root $root -ChildPath $destination
    if ([IO.File]::Exists($destination) -or [IO.Directory]::Exists($destination)) {
        throw "Already exists: $destination"
    }
    [void][IO.Directory]::CreateDirectory($root)

    Invoke-TriDirectoryRelocation -SourcePath $sourceFull -DestinationPath $destination -EscapePath $root

    return Get-Item -LiteralPath $destination -Force
}

function Select-TriProject {
    param(
        [string]$Query,
        [string]$Root,
        [switch]$NonInteractive,
        [switch]$ExistingOnly,
        [string]$StatusMessage = '',
        [string]$GraduateRoot = '',
        [int]$InitialSelected = 0,
        [int]$InitialScrollTop = 0,
        [string]$InitialSelectedName = ''
    )
    $queryText = if ($null -ne $Query) { $Query } else { '' }
    $statusText = if ($null -ne $StatusMessage) { $StatusMessage } else { '' }
    if ($NonInteractive) {
        $trimmedQuery = $queryText.Trim()
        if ([string]::IsNullOrWhiteSpace($trimmedQuery)) {
            throw 'No matching project. Pass a project name, use tri list, or open the interactive selector.'
        }
        $resolvedName = Resolve-TriTargetName -Query $trimmedQuery -Root $Root -NotFoundMessage "No matching project found for '$trimmedQuery'. Use tri new <name> to create one."
        return [pscustomobject]@{ Action = 'Open'; Value = $resolvedName; Values = $null; Target = $null; Query = $queryText; SelectedIndex = 0; ScrollTop = 0 }
    }
    if ([Console]::IsInputRedirected -or [Console]::IsOutputRedirected -or $Host.Name -eq 'Windows PowerShell ISE Host') {
        throw 'Open tri in a PowerShell terminal for interactive selection. For scripts, use tri list, tri new, or tri cd <name> -NonInteractive.'
    }
    Initialize-TriEngine
    [TriV2.Item[]]$items = @()
    if ([IO.Directory]::Exists($Root)) {
        $visits = Read-TriVisits -Root $Root
        $items = [TriV2.Engine]::LoadItems($Root, $visits, $true)
    }
    $gradRootText = if (-not [string]::IsNullOrWhiteSpace($GraduateRoot)) { $GraduateRoot } else { Get-TriGraduateRoot -Root $Root }
    return [TriV2.Engine]::Pick($items, $queryText, $Root, (-not $ExistingOnly), $statusText, $gradRootText, $InitialSelected, $InitialScrollTop, $HOME, $InitialSelectedName)
}
