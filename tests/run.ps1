[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0
$moduleManifest = Join-Path $PSScriptRoot '../Tri/Tri.psd1'
Import-Module $moduleManifest -Force
$script:Passed = 0
$script:Failed = 0
$originalLocation = Get-Location
$originalProcessDir = [Environment]::CurrentDirectory
$originalTriPath = $env:TRI_PATH
$originalTriGraduatePath = $env:TRI_GRADUATE_PATH
$scratch = Join-Path ([IO.Path]::GetTempPath()) ('tri-tests-' + [guid]::NewGuid().ToString('N'))
$root = Join-Path $scratch "projects [test] O'Brien 中文"
[void][IO.Directory]::CreateDirectory($root)
$env:TRI_PATH = $root
$env:TRI_GRADUATE_PATH = $null

function Assert-True { param([bool]$Condition, [string]$Message); if (-not $Condition) { throw $Message } }
function Assert-Equal { param($Actual, $Expected); if ($Actual -ne $Expected) { throw "Expected <$Expected>, got <$Actual>." } }
function Assert-ArrayEqual {
    param($Actual, $Expected)
    $a = if ($null -eq $Actual) { @() } else { @($Actual) }
    $e = if ($null -eq $Expected) { @() } else { @($Expected) }
    if ($a.Count -ne $e.Count) {
        throw "Expected array length $($e.Count) [$($e -join ',')], got $($a.Count) [$($a -join ',')]."
    }
    for ($i = 0; $i -lt $e.Count; $i++) {
        if ($a[$i] -ne $e[$i]) {
            throw "Array mismatch at index $i : expected <$($e[$i])>, got <$($a[$i])> (actual=[$($a -join ',')], expected=[$($e -join ',')])."
        }
    }
}
function Assert-Throws {
    param([scriptblock]$Action, [string]$Pattern = '*')
    $caught = $null
    try { & $Action | Out-Null } catch { $caught = $_ }
    if ($null -eq $caught) { throw 'Expected an exception.' }
    if ($caught.Exception.Message -notlike $Pattern) { throw "Unexpected error: $($caught.Exception.Message)" }
}
function Check {
    param([string]$Name, [scriptblock]$Test)
    try { & $Test; $script:Passed++; Write-Host "PASS $Name" -ForegroundColor Green }
    catch { $script:Failed++; Write-Host "FAIL $Name : $($_.Exception.Message)" -ForegroundColor Red }
    finally {
        Set-Location -LiteralPath $originalLocation.Path
        [Environment]::CurrentDirectory = $originalProcessDir
        $env:TRI_PATH = $root
        $env:TRI_GRADUATE_PATH = $null
    }
}

try {
    Check 'help, version and root dispatch' {
        $help = tri --help
        Assert-True ($help -match 'tri new') 'Missing help text.'
        Assert-True ($help -match 'tri delete') 'Missing delete help text.'
        Assert-True ($help -match 'tri rename') 'Missing rename help text.'
        Assert-True ($help -match 'tri graduate') 'Missing graduate help text.'
        Assert-True ($help -match 'tri migrate') 'Missing migrate help text.'
        Assert-Equal (tri --version) 'tri 1.2.0'
        Assert-Equal (tri root) $root
        Assert-Equal (tri root -Path $scratch) $scratch
    }
    Check 'list does not create missing roots' {
        $missing = Join-Path $scratch 'missing'
        Assert-Equal @(tri list -Path $missing).Count 0
        Assert-True (-not (Test-Path -LiteralPath $missing)) 'Listing mutated the filesystem.'
    }
    Check 'new enters the caller directory and normalizes spaces' {
        tri new redis experiment
        Assert-Equal (Split-Path -Leaf (Get-Location).Path) ((Get-Date -Format 'yyyy-MM-dd') + '-redis-experiment')
        Assert-True (Test-Path -LiteralPath (Join-Path $root '.tri.json')) 'Visit metadata missing.'
    }
    Check 'duplicate creation preserves existing files' {
        $project = @(Get-TriProject redis)[0]
        [IO.File]::WriteAllText((Join-Path $project.Path 'keep.txt'), 'keep')
        Assert-Throws { tri new redis experiment } '*Already exists*'
        Assert-Equal ([IO.File]::ReadAllText((Join-Path $project.Path 'keep.txt'))) 'keep'
    }
    Check 'date-prefixed names are not double-prefixed' {
        $project = New-TriProject '2020-01-02-prior'
        Assert-Equal $project.Name '2020-01-02-prior'
    }
    Check 'date prefixes do not invalidate long project names' {
        $name = 'x' * 110
        $project = New-TriProject $name
        Enter-TriProject $project.Name
        Assert-Equal (Split-Path -Leaf (Get-Location).Path).Length 121
        Assert-Throws { New-TriProject ('x' * 121) } '*at most 120*'
    }
    Check 'Chinese, wildcard characters, apostrophes and metacharacters stay literal' {
        $name = '中文 [demo] O''Brien;$(write-host-owned)'
        $project = New-TriProject $name
        Enter-TriProject $project.Name
        Assert-Equal (Get-Location).Path $project.FullName
        Assert-Equal @(Get-TriProject '中文').Count 1
    }
    Check 'existing project names with spaces remain accessible' {
        $name = '2020-01-01-existing project'
        [void][IO.Directory]::CreateDirectory((Join-Path $root $name))
        tri cd 'existing project' -NonInteractive
        Assert-Equal (Split-Path -Leaf (Get-Location).Path) $name
    }
    Check 'fuzzy subsequence matching finds rds' {
        Assert-Equal @(tri list rds).Count 1
        Assert-True ((tri list rds).Name -like '*redis-experiment') 'Wrong fuzzy result.'
    }
    Check 'matching is case insensitive' {
        Assert-Equal @(tri list REDIS).Count 1
    }
    Check 'space-separated queries find normalized project names' {
        Assert-Equal @(tri list redis experiment).Count 1
        tri cd redis experiment -NonInteractive
        Assert-True ((Get-Location).Path.EndsWith('-redis-experiment')) 'Spaced query missed the project.'
    }
    Check 'exact name wins over unrelated recency' {
        New-TriProject 'api' | Out-Null
        New-TriProject 'application' | Out-Null
        tri cd api -NonInteractive
        Assert-True ((Get-Location).Path.EndsWith('-api')) 'Exact match lost.'
    }
    Check 'ambiguous scripted selection refuses to guess' {
        Assert-Throws { tri cd ap -NonInteractive } '*More than one*'
    }
    Check 'scripted missing selection never creates a project' {
        $before = @(Get-TriProject).Count
        Assert-Throws { tri nothing-matches-xyz -NonInteractive } '*No matching*'
        Assert-Equal @(Get-TriProject).Count $before
    }
    Check 'unsafe Windows names and traversal are rejected' {
        foreach ($name in @('..','../escape','a\b','C:\escape','bad:name','CON','LPT1.txt','trailing.','a*','a?','a|b','a"b')) {
            Assert-Throws { New-TriProject -Name $name }
        }
        Assert-Throws { Enter-TriProject '..' }
    }
    Check 'metadata stays valid across visits and preserves prior entries' {
        tri cd redis -NonInteractive
        tri cd api -NonInteractive
        $state = [IO.File]::ReadAllText((Join-Path $root '.tri.json')) | ConvertFrom-Json
        Assert-Equal $state.Version 1
        Assert-True (@($state.Visits.PSObject.Properties).Count -ge 3) 'Prior visits were lost.'
        Assert-True ((Get-TriProject | Select-Object -First 1).Name.EndsWith('-api')) 'Recent visit was not sorted first.'
    }
    Check 'corrupt metadata is preserved while navigation still works' {
        $badRoot = Join-Path $scratch 'bad-metadata'
        $project = New-TriProject example -Path $badRoot
        $statePath = Join-Path $badRoot '.tri.json'
        [IO.File]::WriteAllText($statePath, '{broken')
        Enter-TriProject $project.Name -Path $badRoot -WarningAction SilentlyContinue
        Assert-Equal (Get-Location).Path $project.FullName
        Assert-Equal ([IO.File]::ReadAllText($statePath)) '{broken'
    }
    Check 'path override does not alter the configured default' {
        $otherRoot = Join-Path $scratch 'other'
        tri new elsewhere -Path $otherRoot
        Assert-Equal (Split-Path -Parent (Get-Location).Path) $otherRoot
        Assert-Equal $env:TRI_PATH $root
    }
    Check 'recent sorting does not modify project directory timestamps' {
        $project = @(Get-TriProject redis)[0]
        $old = [datetime]::Parse('2020-01-01T00:00:00Z', [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::RoundtripKind)
        [IO.Directory]::SetLastWriteTimeUtc($project.Path, $old)
        Enter-TriProject $project.Name
        Assert-Equal ([IO.Directory]::GetLastWriteTimeUtc($project.Path)) $old
    }
    Check 'Unicode display widths' {
        Assert-Equal ([TriV1.Engine]::DisplayWidth('中文')) 4
        Assert-Equal ([TriV1.Engine]::DisplayWidth('hello')) 5
        Assert-Equal ([TriV1.Engine]::DisplayWidth("e$([char]0x301)")) 1
    }
    Check '5000 projects can be ranked without invoking filesystem commands' {
        $items = New-Object 'System.Collections.Generic.List[TriV1.Item]'
        for ($i = 0; $i -lt 5000; $i++) {
            $item = New-Object TriV1.Item
            $item.Name = "2020-01-01-project-$i"
            $item.LastUsed = [datetime]::UtcNow
            $items.Add($item)
        }
        $watch = [Diagnostics.Stopwatch]::StartNew()
        $ranked = [TriV1.Engine]::Rank($items.ToArray(), 'prj')
        $watch.Stop()
        Assert-Equal $ranked.Length 5000
        Assert-True ($watch.ElapsedMilliseconds -lt 2000) "Ranking took $($watch.ElapsedMilliseconds) ms."
        Write-Host "  ranking 5000 projects: $($watch.ElapsedMilliseconds) ms"
    }
    Check 'Git clone, worktree, conflicts and failures' {
        $source = Join-Path $scratch 'source repo 中文'
        [void][IO.Directory]::CreateDirectory($source)
        & git init --quiet $source
        [IO.File]::WriteAllText((Join-Path $source 'file.txt'), 'original')
        & git -C $source add -- file.txt
        & git -C $source -c user.name=TriTests -c user.email=tri@example.invalid -c commit.gpgSign=false commit --quiet -m initial
        if ($LASTEXITCODE -ne 0) { throw 'Cannot create local Git fixture.' }
        tri clone $source 'cloned project'
        Assert-True (Test-Path -LiteralPath (Join-Path (Get-Location).Path 'file.txt')) 'Clone missing files.'
        Assert-Throws { tri clone $source 'cloned project' } '*Already exists*'
        tri worktree $source 'branch test'
        Assert-True (Test-Path -LiteralPath (Join-Path (Get-Location).Path '.git') -PathType Leaf) 'Not a linked worktree.'
        $symbolic = & git symbolic-ref -q HEAD
        Assert-Equal $LASTEXITCODE 1
        $before = (Get-Location).Path
        Assert-Throws { tri clone (Join-Path $scratch 'no-such-repo') 'failed-clone' } '*Git failed*'
        Assert-Equal (Get-Location).Path $before
        Assert-Throws { tri worktree $root 'failed-worktree' } '*Git failed*'
        Assert-Equal (Get-Location).Path $before
    }

    # --- v1.1.0 tests ---

    Check 'non-greedy fuzzy scoring and MatchedIndices' {
        $stamp = [datetime]::UtcNow
        $a = New-Object TriV1.Item
        $a.Name = '2026-01-01-a-very-long-experiment-api'
        $a.LastUsed = $stamp
        $x = New-Object TriV1.Item
        $x.Name = '2026-01-01-x-very-long-experiment-api'
        $x.LastUsed = $stamp

        $ranked = [TriV1.Engine]::Rank(@($a, $x), 'api')
        Assert-Equal $ranked.Length 2
        Assert-ArrayEqual $ranked[0].MatchedIndices @(34, 35, 36)
        Assert-ArrayEqual $ranked[1].MatchedIndices @(34, 35, 36)
        Assert-True ([math]::Abs($ranked[0].Score - $ranked[1].Score) -lt 1e-9) "Expected equal scores, got $($ranked[0].Score) vs $($ranked[1].Score)."

        $spaced = New-Object TriV1.Item
        $spaced.Name = '2026-01-01-foo  bar'
        $spaced.LastUsed = $stamp
        $spacedRanked = [TriV1.Engine]::Rank(@($spaced), 'foo bar')
        Assert-Equal $spacedRanked.Length 1
        Assert-ArrayEqual $spacedRanked[0].MatchedIndices @(11, 12, 13, 14, 16, 17, 18)

        $emptyRanked = [TriV1.Engine]::Rank(@($spaced), '')
        Assert-Equal $emptyRanked.Length 1
        Assert-True ($null -ne $emptyRanked[0].MatchedIndices) 'MatchedIndices should not be null for empty query.'
        Assert-Equal $emptyRanked[0].MatchedIndices.Length 0
    }

    Check 'space-normalized exact match avoids false ambiguity in NonInteractive mode' {
        $exactRoot = Join-Path $scratch 'exact-space-match'
        [void][IO.Directory]::CreateDirectory((Join-Path $exactRoot '2026-01-01-redis-experiment'))
        [void][IO.Directory]::CreateDirectory((Join-Path $exactRoot '2026-01-01-redis-experiment-2'))
        tri cd redis experiment -NonInteractive -Path $exactRoot
        Assert-Equal (Split-Path -Leaf (Get-Location).Path) '2026-01-01-redis-experiment'
    }

    Check 'precompiled engine DLL cache and fresh subprocess load' {
        $moduleDir = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../Tri'))
        $engineSource = Join-Path $moduleDir 'Engine.cs'
        $sha = [System.Security.Cryptography.SHA256]::Create()
        try {
            $hash = ([BitConverter]::ToString($sha.ComputeHash([IO.File]::ReadAllBytes($engineSource))).Replace('-', '').ToLowerInvariant()).Substring(0, 12)
        } finally {
            $sha.Dispose()
        }
        $major = [Environment]::Version.Major
        $runtimeTag = if ($PSVersionTable.ContainsKey('PSEdition') -and $PSVersionTable.PSEdition -eq 'Core') { "netcore$major" } else { "netfx$major" }
        Assert-True ($runtimeTag -match '^(netcore|netfx)\d+$') "Unexpected runtime tag format: $runtimeTag"
        $dllName = "Tri.Engine.$runtimeTag.$hash.dll"
        $bundledDll = Join-Path $moduleDir "bin\$dllName"
        $cacheDll = Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) "Tri\cache\$dllName"

        $foundOnDisk = [IO.File]::Exists($bundledDll) -or [IO.File]::Exists($cacheDll)
        Assert-True $foundOnDisk "Expected precompiled DLL '$dllName' in '$bundledDll' or '$cacheDll'."

        $loadedLoc = [TriV1.Engine].Assembly.Location
        Assert-True (-not [string]::IsNullOrWhiteSpace($loadedLoc)) 'Engine assembly was not loaded from disk.'
        Assert-Equal ([IO.Path]::GetFileName($loadedLoc).ToLowerInvariant()) $dllName.ToLowerInvariant()

        $hostExe = (Get-Process -Id $PID).MainModule.FileName
        $resolvedManifest = [IO.Path]::GetFullPath($moduleManifest)
        $subCmd = "& { `$ErrorActionPreference='Stop'; Import-Module '$($resolvedManifest.Replace("'", "''"))' -Force; Get-TriProject -Path '$($root.Replace("'", "''"))' | Out-Null; [TriV1.Engine].Assembly.Location }"
        $subOut = @(& $hostExe -NoProfile -Command $subCmd)
        Assert-Equal $LASTEXITCODE 0
        $subLoc = ($subOut | Select-Object -Last 1).Trim()
        Assert-True ([IO.File]::Exists($subLoc)) "Subprocess reported non-existent assembly path: $subLoc"
        Assert-Equal ([IO.Path]::GetFileName($subLoc).ToLowerInvariant()) $dllName.ToLowerInvariant()
    }

    Check 'Remove-TriProject, tri rm and tri delete' {
        $rmRoot = Join-Path $scratch 'remove-root'
        $keep = New-TriProject '2026-01-01-keep' -Path $rmRoot
        $viaRm = New-TriProject '2026-01-02-via-rm' -Path $rmRoot
        $viaDel = New-TriProject '2026-01-03-via-del' -Path $rmRoot
        Enter-TriProject $keep.Name -Path $rmRoot
        Enter-TriProject $viaRm.Name -Path $rmRoot
        Enter-TriProject $viaDel.Name -Path $rmRoot
        Set-Location -LiteralPath $originalLocation.Path

        # -WhatIf leaves directory intact
        Remove-TriProject -Name $viaRm.Name -Path $rmRoot -WhatIf
        Assert-True (Test-Path -LiteralPath $viaRm.FullName) '-WhatIf deleted the project.'

        # tri rm deletes directory and removes visit entry
        tri rm $viaRm.Name -Path $rmRoot
        Assert-True (-not (Test-Path -LiteralPath $viaRm.FullName)) 'tri rm did not delete directory.'
        $state = [IO.File]::ReadAllText((Join-Path $rmRoot '.tri.json')) | ConvertFrom-Json
        $keys = @($state.Visits.PSObject.Properties | ForEach-Object { $_.Name })
        Assert-True ($keys -notcontains $viaRm.Name) 'Removed project still in .tri.json.'
        Assert-True ($keys -contains $keep.Name) 'Surviving project missing from .tri.json.'

        # tri delete works identically
        tri delete $viaDel.Name -Path $rmRoot
        Assert-True (-not (Test-Path -LiteralPath $viaDel.FullName)) 'tri delete did not delete directory.'
        $state = [IO.File]::ReadAllText((Join-Path $rmRoot '.tri.json')) | ConvertFrom-Json
        $keys = @($state.Visits.PSObject.Properties | ForEach-Object { $_.Name })
        Assert-True ($keys -notcontains $viaDel.Name) 'Deleted project still in .tri.json.'

        # Delete when both PowerShell CWD and process CWD are inside a subdirectory of the project
        $inside = New-TriProject '2026-01-04-inside-cwd' -Path $rmRoot
        $nested = Join-Path $inside.FullName 'sub\deep'
        [void][IO.Directory]::CreateDirectory($nested)
        Set-Location -LiteralPath $nested
        [Environment]::CurrentDirectory = $nested
        Remove-TriProject -Name $inside.Name -Path $rmRoot
        Assert-True (-not (Test-Path -LiteralPath $inside.FullName)) 'Failed to delete project while CWD was inside it.'
        Assert-Equal ([IO.Path]::GetFullPath((Get-Location).Path).TrimEnd('\')) ([IO.Path]::GetFullPath($rmRoot).TrimEnd('\'))
        Assert-Equal ([IO.Path]::GetFullPath([Environment]::CurrentDirectory).TrimEnd('\')) ([IO.Path]::GetFullPath($rmRoot).TrimEnd('\'))

        # Reject traversal, missing project, and empty usage
        Assert-Throws { Remove-TriProject -Name '..' -Path $rmRoot }
        Assert-Throws { Remove-TriProject -Name '../escape' -Path $rmRoot }
        Assert-Throws { Remove-TriProject -Name '2020-01-01-missing' -Path $rmRoot } '*does not exist*'
        Assert-Throws { tri rm -Path $rmRoot } '*Usage*'

        # Junction deletion removes ONLY the junction, preserving external target contents
        $extTarget = Join-Path $scratch 'junction-target'
        [void][IO.Directory]::CreateDirectory($extTarget)
        $preciousFile = Join-Path $extTarget 'precious.txt'
        [IO.File]::WriteAllText($preciousFile, 'do-not-delete')
        $junctionName = '2026-01-05-ext-junction'
        $junctionPath = Join-Path $rmRoot $junctionName
        New-Item -ItemType Junction -Path $junctionPath -Target $extTarget | Out-Null
        Assert-True ((([IO.File]::GetAttributes($junctionPath)) -band [IO.FileAttributes]::ReparsePoint) -ne 0) 'Junction lacks ReparsePoint attribute.'
        tri delete $junctionName -Path $rmRoot
        Assert-True (-not (Test-Path -LiteralPath $junctionPath)) 'Junction was not removed.'
        Assert-True (Test-Path -LiteralPath $extTarget) 'Junction target directory was deleted!'
        Assert-Equal ([IO.File]::ReadAllText($preciousFile)) 'do-not-delete'
    }

    Check 'Rename-TriProject, tri mv and tri rename' {
        $mvRoot = Join-Path $scratch 'rename-root'
        $prior = New-TriProject '2020-01-02-prior' -Path $mvRoot
        [IO.File]::WriteAllText((Join-Path $prior.FullName 'marker.txt'), 'kept')
        Enter-TriProject $prior.Name -Path $mvRoot
        Set-Location -LiteralPath $originalLocation.Path

        $beforeState = [IO.File]::ReadAllText((Join-Path $mvRoot '.tri.json')) | ConvertFrom-Json
        $originalStamp = $beforeState.Visits.'2020-01-02-prior'
        Assert-True ($null -ne $originalStamp) 'Expected visit timestamp before rename.'

        # Preserve original date prefix when omitted, transfer visit timestamp
        tri mv '2020-01-02-prior' 'renamed' -Path $mvRoot
        $renamedPath = Join-Path $mvRoot '2020-01-02-renamed'
        Assert-True (Test-Path -LiteralPath $renamedPath) 'Renamed directory missing.'
        Assert-True (-not (Test-Path -LiteralPath $prior.FullName)) 'Old directory still exists.'
        Assert-Equal ([IO.File]::ReadAllText((Join-Path $renamedPath 'marker.txt'))) 'kept'
        $afterState = [IO.File]::ReadAllText((Join-Path $mvRoot '.tri.json')) | ConvertFrom-Json
        $afterKeys = @($afterState.Visits.PSObject.Properties | ForEach-Object { $_.Name })
        Assert-True ($afterKeys -contains '2020-01-02-renamed') 'New key missing from .tri.json.'
        Assert-True ($afterKeys -notcontains '2020-01-02-prior') 'Old key remained in .tri.json.'
        Assert-Equal $afterState.Visits.'2020-01-02-renamed' $originalStamp

        # Explicit date prefix respected
        tri rename '2020-01-02-renamed' '2025-06-15-explicit' -Path $mvRoot
        $explicitPath = Join-Path $mvRoot '2025-06-15-explicit'
        Assert-True (Test-Path -LiteralPath $explicitPath) 'Explicit date rename failed.'
        Assert-True (-not (Test-Path -LiteralPath $renamedPath)) 'Previous directory remained after explicit rename.'
        $explicitState = [IO.File]::ReadAllText((Join-Path $mvRoot '.tri.json')) | ConvertFrom-Json
        Assert-Equal $explicitState.Visits.'2025-06-15-explicit' $originalStamp

        # Rename while CWD (PS and Win32) is directly inside the project
        Set-Location -LiteralPath $explicitPath
        [Environment]::CurrentDirectory = $explicitPath
        $movedRootRes = Rename-TriProject -Name '2025-06-15-explicit' -NewName 'moved-self' -Path $mvRoot
        $movedSelfPath = Join-Path $mvRoot '2025-06-15-moved-self'
        Assert-Equal $movedRootRes.Name '2025-06-15-moved-self'
        Assert-Equal ([IO.Path]::GetFullPath((Get-Location).Path).TrimEnd('\')) ([IO.Path]::GetFullPath($movedSelfPath).TrimEnd('\'))
        Assert-Equal ([IO.Path]::GetFullPath([Environment]::CurrentDirectory).TrimEnd('\')) ([IO.Path]::GetFullPath($movedSelfPath).TrimEnd('\'))

        # Rename while CWD (PS and Win32) is inside a nested subdirectory
        $nestedSub = Join-Path $movedSelfPath 'sub\leaf'
        [void][IO.Directory]::CreateDirectory($nestedSub)
        Set-Location -LiteralPath $nestedSub
        [Environment]::CurrentDirectory = $nestedSub
        Rename-TriProject -Name '2025-06-15-moved-self' -NewName 'moved-sub' -Path $mvRoot | Out-Null
        $expectedNested = Join-Path $mvRoot '2025-06-15-moved-sub\sub\leaf'
        Assert-Equal ([IO.Path]::GetFullPath((Get-Location).Path).TrimEnd('\')) ([IO.Path]::GetFullPath($expectedNested).TrimEnd('\'))
        Assert-Equal ([IO.Path]::GetFullPath([Environment]::CurrentDirectory).TrimEnd('\')) ([IO.Path]::GetFullPath($expectedNested).TrimEnd('\'))
        Set-Location -LiteralPath $originalLocation.Path
        [Environment]::CurrentDirectory = $originalProcessDir

        # Case-only rename on Windows
        $demo = New-TriProject '2020-01-02-demo' -Path $mvRoot
        Enter-TriProject $demo.Name -Path $mvRoot
        Set-Location -LiteralPath $originalLocation.Path
        Rename-TriProject -Name '2020-01-02-demo' -NewName '2020-01-02-Demo' -Path $mvRoot | Out-Null
        $diskNames = @(Get-ChildItem -LiteralPath $mvRoot -Directory | ForEach-Object { $_.Name })
        Assert-True ($diskNames -ccontains '2020-01-02-Demo') "Case-only rename did not update directory casing on disk. Found: $($diskNames -join ', ')"
        $caseState = [IO.File]::ReadAllText((Join-Path $mvRoot '.tri.json')) | ConvertFrom-Json
        $caseKeys = @($caseState.Visits.PSObject.Properties | ForEach-Object { $_.Name })
        Assert-True ($caseKeys -ccontains '2020-01-02-Demo') 'Case-only rename did not update visit key casing.'
        Assert-True (-not ($caseKeys -ccontains '2020-01-02-demo')) 'Old lowercase visit key remained after case-only rename.'

        # Rejections: identical name, collision, invalid chars, >120 chars after date prefix, missing source
        Assert-Throws { Rename-TriProject -Name '2020-01-02-Demo' -NewName '2020-01-02-Demo' -Path $mvRoot } '*must be different*'
        Assert-Throws { Rename-TriProject -Name '2020-01-02-Demo' -NewName 'Demo' -Path $mvRoot } '*must be different*'
        New-TriProject '2020-01-02-collision' -Path $mvRoot | Out-Null
        Assert-Throws { Rename-TriProject -Name '2020-01-02-Demo' -NewName 'collision' -Path $mvRoot } '*Already exists*'
        foreach ($bad in @('bad:name', '../escape', 'a/b', 'CON', 'trailing.', 'a*b')) {
            Assert-Throws { Rename-TriProject -Name '2020-01-02-Demo' -NewName $bad -Path $mvRoot }
        }
        Assert-Throws { Rename-TriProject -Name '2020-01-02-Demo' -NewName ('z' * 121) -Path $mvRoot } '*at most 120*'
        Assert-Throws { Rename-TriProject -Name '2020-01-02-Demo' -NewName ('2020-01-02-' + ('z' * 121)) -Path $mvRoot } '*at most 120*'
        Assert-Throws { Rename-TriProject -Name '2020-01-02-missing' -NewName 'anything' -Path $mvRoot } '*does not exist*'
    }

    Check 'stale visit pruning removes deleted directories while preserving live projects' {
        $pruneRoot = Join-Path $scratch 'prune-root'
        $alpha = New-TriProject '2026-01-01-alpha' -Path $pruneRoot
        $beta = New-TriProject '2026-01-02-beta' -Path $pruneRoot
        $gamma = New-TriProject '2026-01-03-gamma' -Path $pruneRoot
        Enter-TriProject $alpha.Name -Path $pruneRoot
        Enter-TriProject $beta.Name -Path $pruneRoot
        Enter-TriProject $gamma.Name -Path $pruneRoot
        Set-Location -LiteralPath $originalLocation.Path

        # Manually remove beta on disk without going through Remove-TriProject
        Remove-Item -LiteralPath $beta.FullName -Recurse -Force

        # Entering another project triggers stale visit pruning
        Enter-TriProject $alpha.Name -Path $pruneRoot
        $state = [IO.File]::ReadAllText((Join-Path $pruneRoot '.tri.json')) | ConvertFrom-Json
        $keys = @($state.Visits.PSObject.Properties | ForEach-Object { $_.Name })
        Assert-True ($keys -notcontains $beta.Name) 'Stale entry for deleted project was not pruned.'
        Assert-True ($keys -contains $alpha.Name) 'Entered project missing from visits.'
        Assert-True ($keys -contains $gamma.Name) 'Existing unvisited project was wrongly pruned.'
    }

    Check '-- separator escapes leading-dash names and prevents parameter hijacking' {
        $dashRoot = Join-Path $scratch 'dash-root'
        $env:TRI_PATH = $dashRoot
        $today = Get-Date -Format 'yyyy-MM-dd'

        tri new -- -leading-dash
        Assert-Equal (Split-Path -Leaf (Get-Location).Path) "$today--leading-dash"

        tri new -- -p
        Assert-Equal (Split-Path -Leaf (Get-Location).Path) "$today--p"
        Assert-Equal (Split-Path -Parent (Get-Location).Path) $dashRoot

        tri new -Path $dashRoot -- -Path
        Assert-Equal (Split-Path -Leaf (Get-Location).Path) "$today--Path"

        tri cd -NonInteractive -Path $dashRoot -- -p
        Assert-Equal (Split-Path -Leaf (Get-Location).Path) "$today--p"
    }

    Check 'Git subdirectory worktree and URL default name / PR parsing' {
        $gitRoot = Join-Path $scratch 'git-enhancements'
        $repoDir = Join-Path $scratch 'my-repo-root'
        [void][IO.Directory]::CreateDirectory($repoDir)
        & git init --quiet $repoDir
        [IO.File]::WriteAllText((Join-Path $repoDir 'README.md'), 'hello')
        & git -C $repoDir add -- README.md
        & git -C $repoDir -c user.name=TriTests -c user.email=tri@example.invalid -c commit.gpgSign=false commit --quiet -m initial
        if ($LASTEXITCODE -ne 0) { throw 'Cannot create subdirectory Git fixture.' }

        $subDir = Join-Path $repoDir 'src\nested\sub'
        [void][IO.Directory]::CreateDirectory($subDir)
        Set-Location -LiteralPath $subDir
        tri . -Path $gitRoot
        $today = Get-Date -Format 'yyyy-MM-dd'
        Assert-Equal (Split-Path -Leaf (Get-Location).Path) "$today-my-repo-root"
        Assert-True (Test-Path -LiteralPath (Join-Path (Get-Location).Path '.git') -PathType Leaf) 'Subdirectory tri . did not create a linked worktree.'

        # Unit test Get-TriCloneDefaultName offline via module scope
        $mod = Get-Module Tri
        Assert-Equal (& $mod { Get-TriCloneDefaultName -CloneSource 'https://github.com/owner/repo.git' }) 'owner-repo'
        Assert-Equal (& $mod { Get-TriCloneDefaultName -CloneSource 'https://github.com/owner/repo' }) 'owner-repo'
        Assert-Equal (& $mod { Get-TriCloneDefaultName -CloneSource 'https://example.com/repo.git' }) 'repo'
        Assert-Equal (& $mod { Get-TriCloneDefaultName -CloneSource 'https://example.com/repo/' }) 'repo'
        Assert-Equal (& $mod { Get-TriCloneDefaultName -CloneSource 'git@github.com:owner/repo.git' }) 'owner-repo'
        Assert-Equal (& $mod { Get-TriCloneDefaultName -CloneSource 'git@example.com:repo.git' }) 'repo'
        Assert-Equal (& $mod { Get-TriCloneDefaultName -CloneSource 'ssh://git@example.com/repo.git' }) 'repo'
        Assert-Equal (& $mod { Get-TriCloneDefaultName -CloneSource 'ssh://git@example.com/org/team/repo.git' }) 'team-repo'

        # Verify New-TriClone GitHub PR URL parsing (/files, query, fragment) offline by stubbing Invoke-TriGit
        $origGit = & $mod { (Get-Command Invoke-TriGit -CommandType Function).ScriptBlock }
        $gitCalls = New-Object 'System.Collections.Generic.List[object]'
        try {
            & $mod {
                param($calls)
                $script:__TestGitCalls = $calls
                function script:Invoke-TriGit {
                    param([string[]]$Arguments)
                    $script:__TestGitCalls.Add($Arguments)
                    if ($Arguments.Count -ge 4 -and $Arguments[0] -eq 'clone') {
                        [void][IO.Directory]::CreateDirectory($Arguments[3])
                    }
                }
            } $gitCalls

            $prItem = & $mod { param($r) New-TriClone -Repository 'https://github.com/octocat/hello-world/pull/42/files?w=1#diff-abc' -Name '' -Root $r } $gitRoot
            $expectedDest = Join-Path $gitRoot "$today-octocat-hello-world"
            Assert-Equal $prItem.Name "$today-octocat-hello-world"
            Assert-Equal $gitCalls.Count 3
            Assert-ArrayEqual $gitCalls[0] @('clone', '--', 'https://github.com/octocat/hello-world.git', $expectedDest)
            Assert-ArrayEqual $gitCalls[1] @('-C', $expectedDest, 'fetch', 'origin', 'refs/pull/42/head')
            Assert-ArrayEqual $gitCalls[2] @('-C', $expectedDest, 'checkout', '--detach', 'FETCH_HEAD')

            $gitCalls.Clear()
            $prCustom = & $mod { param($r) New-TriClone -Repository 'https://github.com/octocat/hello-world/pull/99/commits' -Name 'pr-99' -Root $r } $gitRoot
            $expectedCustom = Join-Path $gitRoot "$today-pr-99"
            Assert-Equal $prCustom.Name "$today-pr-99"
            Assert-Equal $gitCalls.Count 3
            Assert-ArrayEqual $gitCalls[0] @('clone', '--', 'https://github.com/octocat/hello-world.git', $expectedCustom)
            Assert-ArrayEqual $gitCalls[1] @('-C', $expectedCustom, 'fetch', 'origin', 'refs/pull/99/head')
            Assert-ArrayEqual $gitCalls[2] @('-C', $expectedCustom, 'checkout', '--detach', 'FETCH_HEAD')
        } finally {
            & $mod {
                param($sb)
                Set-Item Function:\Invoke-TriGit -Value $sb
                Remove-Variable -Name __TestGitCalls -Scope Script -ErrorAction SilentlyContinue
            } $origGit
        }
    }

    Check 'nested junction deletion safety and read-only files' {
        $nestRoot = Join-Path $scratch 'nested-junction-root'
        $proj = New-TriProject '2026-01-10-has-nested-link' -Path $nestRoot
        $extTarget = Join-Path $scratch 'nested-junction-target'
        [void][IO.Directory]::CreateDirectory($extTarget)
        $extFile = Join-Path $extTarget 'untouched.txt'
        [IO.File]::WriteAllText($extFile, 'safe-content')

        $nestedLink = Join-Path $proj.FullName 'nested-link'
        & cmd /c mklink /J "$nestedLink" "$extTarget" | Out-Null
        Assert-Equal $LASTEXITCODE 0
        Assert-True ((([IO.File]::GetAttributes($nestedLink)) -band [IO.FileAttributes]::ReparsePoint) -ne 0) 'Nested junction lacks ReparsePoint attribute.'

        $roFile = Join-Path $proj.FullName 'readonly.txt'
        [IO.File]::WriteAllText($roFile, 'locked-attr')
        [IO.File]::SetAttributes($roFile, ([IO.File]::GetAttributes($roFile) -bor [IO.FileAttributes]::ReadOnly))

        Remove-TriProject -Name $proj.Name -Path $nestRoot
        Assert-True (-not (Test-Path -LiteralPath $proj.FullName)) 'Project with nested junction and read-only file was not removed.'
        Assert-True (Test-Path -LiteralPath $extTarget) 'External junction target directory was deleted!'
        Assert-True (Test-Path -LiteralPath $extFile) 'File inside external junction target was deleted!'
        Assert-Equal ([IO.File]::ReadAllText($extFile)) 'safe-content'
    }

    Check 'bare date prefix is rejected by New-TriProject and Rename-TriProject' {
        $bareRoot = Join-Path $scratch 'bare-date-root'
        $existing = New-TriProject '2026-11-30-valid' -Path $bareRoot
        Assert-Throws { New-TriProject -Name '2026-11-30-' -Path $bareRoot } '*after the date prefix*'
        Assert-Throws { Rename-TriProject -Name $existing.Name -NewName '2026-11-30-' -Path $bareRoot } '*after the date prefix*'
        Assert-True (Test-Path -LiteralPath $existing.FullName) 'Existing project was altered after rejected rename.'
        Assert-Equal @(Get-ChildItem -LiteralPath $bareRoot -Directory).Count 1
    }

    Check 'wildcard bracket root does not create project in sibling directory' {
        $bracketRoot = Join-Path $scratch 'tries [1]'
        $siblingRoot = Join-Path $scratch 'tries 1'
        [void][IO.Directory]::CreateDirectory($bracketRoot)
        [void][IO.Directory]::CreateDirectory($siblingRoot)

        $created = New-TriProject -Name 'hello' -Path $bracketRoot
        $today = Get-Date -Format 'yyyy-MM-dd'
        Assert-Equal $created.Name "$today-hello"
        Assert-True (Test-Path -LiteralPath (Join-Path $bracketRoot "$today-hello")) 'Project was not created inside wildcard bracket root.'
        Assert-Equal @(Get-ChildItem -LiteralPath $siblingRoot).Count 0
    }

    Check 'end-to-end LoadItems + Rank performance for 5000 projects (< 200ms)' {
        $scaleRoot = Join-Path $scratch 'scale-5000'
        [void][IO.Directory]::CreateDirectory($scaleRoot)
        [void][IO.Directory]::CreateDirectory((Join-Path $scaleRoot '.hidden-dir'))
        $visits = @{}
        $now = [datetime]::UtcNow
        for ($i = 0; $i -lt 5000; $i++) {
            $dirName = "2020-01-01-project-$i"
            [void][IO.Directory]::CreateDirectory((Join-Path $scaleRoot $dirName))
            if (($i % 10) -eq 0) {
                $visits[$dirName] = $now.AddMinutes(-$i)
            }
        }
        $watch = [Diagnostics.Stopwatch]::StartNew()
        $loaded = [TriV1.Engine]::LoadItems($scaleRoot, $visits)
        $ranked = [TriV1.Engine]::Rank($loaded, 'prj')
        $watch.Stop()
        Assert-Equal $loaded.Length 5000
        Assert-Equal $ranked.Length 5000
        $loadAndRankLimitMs = if ($env:CI) { 1000 } else { 200 }
        Assert-True ($watch.ElapsedMilliseconds -lt $loadAndRankLimitMs) "LoadItems + Rank took $($watch.ElapsedMilliseconds) ms (limit $loadAndRankLimitMs ms)."
        Write-Host "  LoadItems + Rank 5000 projects: $($watch.ElapsedMilliseconds) ms"
    }

    # --- v1.2.0 tests ---

    Check 'LineBuffer grapheme-aware cursor editing (ASCII, CJK, combining marks, surrogate emoji)' {
        $assertValidUtf16 = {
            param([string]$Text)
            for ($i = 0; $i -lt $Text.Length; $i++) {
                if ([char]::IsHighSurrogate($Text[$i])) {
                    Assert-True (($i + 1 -lt $Text.Length) -and [char]::IsLowSurrogate($Text[$i + 1])) "Lone high surrogate at index $i."
                    $i++
                } elseif ([char]::IsLowSurrogate($Text[$i])) {
                    throw "Lone low surrogate at index $i."
                }
            }
        }

        # ASCII cursor movement, middle insertion, Backspace, Delete, DeleteWordBackward, Clear
        $buf = New-Object TriV1.LineBuffer('hello world')
        Assert-Equal $buf.Text 'hello world'
        Assert-Equal $buf.ElementCount 11
        Assert-Equal $buf.Cursor 11

        $buf.MoveRight()
        Assert-Equal $buf.Cursor 11
        $buf.MoveHome()
        Assert-Equal $buf.Cursor 0
        $buf.MoveLeft()
        Assert-Equal $buf.Cursor 0
        $buf.MoveEnd()
        Assert-Equal $buf.Cursor 11

        for ($i = 0; $i -lt 6; $i++) { $buf.MoveLeft() }
        Assert-Equal $buf.Cursor 5
        $buf.InsertChar('!', 100)
        Assert-Equal $buf.Text 'hello! world'
        Assert-Equal $buf.Cursor 6
        Assert-Equal $buf.ElementCount 12

        $buf.Backspace()
        Assert-Equal $buf.Text 'hello world'
        Assert-Equal $buf.Cursor 5

        $buf.Delete()
        Assert-Equal $buf.Text 'helloworld'
        Assert-Equal $buf.Cursor 5

        $buf.InsertChar(' ', 100)
        Assert-Equal $buf.Text 'hello world'
        Assert-Equal $buf.Cursor 6

        # DeleteWordBackward preserves text after cursor
        $buf.DeleteWordBackward()
        Assert-Equal $buf.Text 'world'
        Assert-Equal $buf.Cursor 0
        Assert-Equal $buf.ElementCount 5

        $buf.SetText('alpha beta gamma')
        for ($i = 0; $i -lt 6; $i++) { $buf.MoveLeft() }
        Assert-Equal $buf.Cursor 10
        $buf.DeleteWordBackward()
        Assert-Equal $buf.Text 'alpha  gamma'
        Assert-Equal $buf.Cursor 6
        $buf.DeleteWordBackward()
        Assert-Equal $buf.Text ' gamma'
        Assert-Equal $buf.Cursor 0

        $buf.Clear()
        Assert-Equal $buf.Text ''
        Assert-Equal $buf.Cursor 0
        Assert-Equal $buf.ElementCount 0

        # CJK editing
        $buf.SetText('中文测试')
        Assert-Equal $buf.ElementCount 4
        Assert-Equal $buf.Cursor 4
        $buf.MoveLeft()
        $buf.MoveLeft()
        Assert-Equal $buf.Cursor 2
        $buf.InsertChar('好', 100)
        Assert-Equal $buf.Text '中文好测试'
        Assert-Equal $buf.Cursor 3
        Assert-Equal $buf.ElementCount 5
        $buf.Delete()
        Assert-Equal $buf.Text '中文好试'
        Assert-Equal $buf.Cursor 3
        Assert-Equal $buf.ElementCount 4
        $buf.Backspace()
        Assert-Equal $buf.Text '中文试'
        Assert-Equal $buf.Cursor 2
        Assert-Equal $buf.ElementCount 3

        # Combining marks (e + U+0301) treated as a single text element
        $acute = "e$([char]0x0301)"
        $buf.SetText("a${acute}b")
        Assert-Equal $buf.ElementCount 3
        Assert-Equal $buf.Cursor 3
        $buf.MoveLeft()
        Assert-Equal $buf.Cursor 2
        $buf.Backspace()
        Assert-Equal $buf.Text 'ab'
        Assert-Equal $buf.ElementCount 2
        Assert-Equal $buf.Cursor 1

        $buf.Clear()
        $buf.InsertChar('e', 100)
        $buf.InsertChar([char]0x0301, 100)
        $buf.InsertChar('x', 100)
        Assert-Equal $buf.Text "${acute}x"
        Assert-Equal $buf.ElementCount 2
        Assert-Equal $buf.Cursor 2
        $buf.MoveHome()
        $buf.Delete()
        Assert-Equal $buf.Text 'x'
        Assert-Equal $buf.ElementCount 1
        Assert-Equal $buf.Cursor 0

        # Surrogate-pair emoji (U+1F680 rocket) moves and deletes as one whole element without lone surrogates
        $rocket = [char]::ConvertFromUtf32(0x1F680)
        Assert-Equal $rocket.Length 2

        $buf.SetText('ab')
        $buf.MoveLeft()
        $buf.InsertChar($rocket[0], 100)
        $buf.InsertChar($rocket[1], 100)
        & $assertValidUtf16 $buf.Text
        Assert-Equal $buf.Text "a${rocket}b"
        Assert-Equal $buf.ElementCount 3
        Assert-Equal $buf.Cursor 2

        # Lone low surrogate is safely ignored
        $buf.MoveEnd()
        $buf.InsertChar($rocket[1], 100)
        & $assertValidUtf16 $buf.Text
        Assert-Equal $buf.Text "a${rocket}b"
        Assert-Equal $buf.ElementCount 3

        # Backspace removes full surrogate pair
        $buf.MoveLeft()
        Assert-Equal $buf.Cursor 2
        $buf.Backspace()
        & $assertValidUtf16 $buf.Text
        Assert-Equal $buf.Text 'ab'
        Assert-Equal $buf.ElementCount 2
        Assert-Equal $buf.Cursor 1

        # Delete removes full surrogate pair
        $buf.SetText("a${rocket}b")
        $buf.MoveHome()
        $buf.MoveRight()
        Assert-Equal $buf.Cursor 1
        $buf.Delete()
        & $assertValidUtf16 $buf.Text
        Assert-Equal $buf.Text 'ab'
        Assert-Equal $buf.ElementCount 2
        Assert-Equal $buf.Cursor 1

        # maxElements limit allows combining mark on final element and surrogate pair completion
        $buf.Clear()
        $buf.InsertChar('a', 2)
        $buf.InsertChar($rocket[0], 2)
        $buf.InsertChar($rocket[1], 2)
        $buf.InsertChar('z', 2)
        & $assertValidUtf16 $buf.Text
        Assert-Equal $buf.Text "a${rocket}"
        Assert-Equal $buf.ElementCount 2
        $buf.InsertChar([char]0x0301, 2)
        & $assertValidUtf16 $buf.Text
        Assert-Equal $buf.ElementCount 2
    }

    Check 'worktree deletion automatically prunes main repo metadata' {
        $wtPruneRoot = Join-Path $scratch 'wt-prune-root'
        $pruneRepo = Join-Path $scratch 'wt-prune-source'
        [void][IO.Directory]::CreateDirectory($pruneRepo)
        & git init --quiet $pruneRepo
        [IO.File]::WriteAllText((Join-Path $pruneRepo 'init.txt'), 'v1')
        & git -C $pruneRepo add -- init.txt
        & git -C $pruneRepo -c user.name=TriTests -c user.email=tri@example.invalid -c commit.gpgSign=false commit --quiet -m initial
        if ($LASTEXITCODE -ne 0) { throw 'Cannot create worktree prune Git fixture.' }

        tri worktree $pruneRepo 'wt-prune-test' -Path $wtPruneRoot
        $today = Get-Date -Format 'yyyy-MM-dd'
        $wtName = "$today-wt-prune-test"
        $wtPath = Join-Path $wtPruneRoot $wtName
        Assert-Equal ([IO.Path]::GetFullPath((Get-Location).Path).TrimEnd('\')) ([IO.Path]::GetFullPath($wtPath).TrimEnd('\'))
        Assert-True (Test-Path -LiteralPath (Join-Path $wtPath '.git') -PathType Leaf) 'Worktree .git file missing.'

        $wtListBefore = @(& git -C $pruneRepo worktree list --porcelain | Where-Object { $_ -like 'worktree *' })
        Assert-Equal $wtListBefore.Count 2
        $gitWorktreesDir = Join-Path $pruneRepo '.git\worktrees'
        Assert-True (Test-Path -LiteralPath $gitWorktreesDir) 'Main repo .git\worktrees directory missing.'
        Assert-Equal @(Get-ChildItem -LiteralPath $gitWorktreesDir -Directory).Count 1

        Remove-TriProject -Name $wtName -Path $wtPruneRoot
        Assert-True (-not (Test-Path -LiteralPath $wtPath)) 'Worktree directory was not deleted.'

        $wtListAfter = @(& git -C $pruneRepo worktree list --porcelain | Where-Object { $_ -like 'worktree *' })
        Assert-Equal $wtListAfter.Count 1
        $remainingMeta = if (Test-Path -LiteralPath $gitWorktreesDir) { @(Get-ChildItem -LiteralPath $gitWorktreesDir -Directory).Count } else { 0 }
        Assert-Equal $remainingMeta 0
    }

    Check 'Move-TriProject, tri graduate and tri grad' {
        $gradArea = Join-Path $scratch 'grad-area'
        $gradRoot = Join-Path $gradArea 'tries'
        $envGradDest = Join-Path $scratch 'env-grad-dest'
        $explicitDest = Join-Path $scratch 'explicit-grad-dest'

        # Default graduate destination (parent of $root), strip date prefix, remove visit, enter dir
        $p1 = New-TriProject '2026-03-10-cool-idea' -Path $gradRoot
        $p2 = New-TriProject '2026-03-11-stay' -Path $gradRoot
        [IO.File]::WriteAllText((Join-Path $p1.FullName 'notes.txt'), 'graduated-notes')
        Enter-TriProject $p1.Name -Path $gradRoot
        Enter-TriProject $p2.Name -Path $gradRoot
        Set-Location -LiteralPath $originalLocation.Path

        tri graduate $p1.Name -Path $gradRoot
        $expectedDefaultDest = Join-Path $gradArea 'cool-idea'
        Assert-Equal ([IO.Path]::GetFullPath((Get-Location).Path).TrimEnd('\')) ([IO.Path]::GetFullPath($expectedDefaultDest).TrimEnd('\'))
        Assert-True (-not (Test-Path -LiteralPath $p1.FullName)) 'Original graduated directory still exists.'
        Assert-Equal ([IO.File]::ReadAllText((Join-Path $expectedDefaultDest 'notes.txt'))) 'graduated-notes'
        $gradState = [IO.File]::ReadAllText((Join-Path $gradRoot '.tri.json')) | ConvertFrom-Json
        $gradKeys = @($gradState.Visits.PSObject.Properties | ForEach-Object { $_.Name })
        Assert-True ($gradKeys -notcontains $p1.Name) 'Graduated project remained in .tri.json.'
        Assert-True ($gradKeys -contains $p2.Name) 'Unrelated project missing from .tri.json.'

        # Custom $env:TRI_GRADUATE_PATH with tri grad
        $env:TRI_GRADUATE_PATH = $envGradDest
        tri grad $p2.Name -Path $gradRoot
        $expectedEnvDest = Join-Path $envGradDest 'stay'
        Assert-Equal ([IO.Path]::GetFullPath((Get-Location).Path).TrimEnd('\')) ([IO.Path]::GetFullPath($expectedEnvDest).TrimEnd('\'))
        Assert-True (-not (Test-Path -LiteralPath $p2.FullName)) 'Project graduated via TRI_GRADUATE_PATH still exists in tries.'

        # -Destination overrides $env:TRI_GRADUATE_PATH
        $p3 = New-TriProject '2026-03-12-override-me' -Path $gradRoot
        tri graduate $p3.Name -Destination $explicitDest -Path $gradRoot
        $expectedExplicitDest = Join-Path $explicitDest 'override-me'
        Assert-Equal ([IO.Path]::GetFullPath((Get-Location).Path).TrimEnd('\')) ([IO.Path]::GetFullPath($expectedExplicitDest).TrimEnd('\'))
        Assert-True (-not (Test-Path -LiteralPath (Join-Path $envGradDest 'override-me'))) '-Destination did not override TRI_GRADUATE_PATH.'
        $env:TRI_GRADUATE_PATH = $null

        # Explicit new name (normalized)
        $p4 = New-TriProject '2026-03-13-proto' -Path $gradRoot
        tri grad $p4.Name 'production app' -Destination $explicitDest -Path $gradRoot
        $expectedNamedDest = Join-Path $explicitDest 'production-app'
        Assert-Equal ([IO.Path]::GetFullPath((Get-Location).Path).TrimEnd('\')) ([IO.Path]::GetFullPath($expectedNamedDest).TrimEnd('\'))
        Assert-True (-not (Test-Path -LiteralPath $p4.FullName)) 'Explicitly renamed graduated source still exists.'

        # Explicit absolute target path
        $p5 = New-TriProject '2026-03-14-abs-src' -Path $gradRoot
        $absTarget = Join-Path $scratch 'custom-abs\final-home'
        $movedAbs = Move-TriProject -Name $p5.Name -NewName $absTarget -Path $gradRoot
        Assert-Equal ([IO.Path]::GetFullPath($movedAbs.FullName).TrimEnd('\')) ([IO.Path]::GetFullPath($absTarget).TrimEnd('\'))
        Assert-True (Test-Path -LiteralPath $absTarget) 'Absolute graduate target missing.'
        Assert-True (-not (Test-Path -LiteralPath $p5.FullName)) 'Absolute graduate source still exists.'

        $p5b = New-TriProject '2026-03-14-abs-cli' -Path $gradRoot
        $absTargetCli = Join-Path $scratch 'custom-abs\cli-home'
        tri graduate $p5b.Name $absTargetCli -Path $gradRoot
        Assert-Equal ([IO.Path]::GetFullPath((Get-Location).Path).TrimEnd('\')) ([IO.Path]::GetFullPath($absTargetCli).TrimEnd('\'))

        # CWD inside graduated directory (direct and nested subdirectory) updates cleanly
        $p6 = New-TriProject '2026-03-15-cwd-direct' -Path $gradRoot
        Set-Location -LiteralPath $p6.FullName
        [Environment]::CurrentDirectory = $p6.FullName
        Move-TriProject -Name $p6.Name -Destination $explicitDest -Path $gradRoot | Out-Null
        $expectedCwdDirect = Join-Path $explicitDest 'cwd-direct'
        Assert-Equal ([IO.Path]::GetFullPath((Get-Location).Path).TrimEnd('\')) ([IO.Path]::GetFullPath($expectedCwdDirect).TrimEnd('\'))
        Assert-Equal ([IO.Path]::GetFullPath([Environment]::CurrentDirectory).TrimEnd('\')) ([IO.Path]::GetFullPath($expectedCwdDirect).TrimEnd('\'))

        $p7 = New-TriProject '2026-03-15-cwd-sub' -Path $gradRoot
        $nestedSub = Join-Path $p7.FullName 'sub\deep'
        [void][IO.Directory]::CreateDirectory($nestedSub)
        Set-Location -LiteralPath $nestedSub
        [Environment]::CurrentDirectory = $nestedSub
        Move-TriProject -Name $p7.Name -Destination $explicitDest -Path $gradRoot | Out-Null
        $expectedCwdSub = Join-Path $explicitDest 'cwd-sub\sub\deep'
        Assert-Equal ([IO.Path]::GetFullPath((Get-Location).Path).TrimEnd('\')) ([IO.Path]::GetFullPath($expectedCwdSub).TrimEnd('\'))
        Assert-Equal ([IO.Path]::GetFullPath([Environment]::CurrentDirectory).TrimEnd('\')) ([IO.Path]::GetFullPath($expectedCwdSub).TrimEnd('\'))
        Set-Location -LiteralPath $originalLocation.Path
        [Environment]::CurrentDirectory = $originalProcessDir

        # Graduating a linked Git worktree keeps it a valid linked worktree
        $wtRepo = Join-Path $scratch 'grad-wt-repo'
        [void][IO.Directory]::CreateDirectory($wtRepo)
        & git init --quiet $wtRepo
        [IO.File]::WriteAllText((Join-Path $wtRepo 'app.txt'), 'hello')
        & git -C $wtRepo add -- app.txt
        & git -C $wtRepo -c user.name=TriTests -c user.email=tri@example.invalid -c commit.gpgSign=false commit --quiet -m initial
        if ($LASTEXITCODE -ne 0) { throw 'Cannot create graduate worktree Git fixture.' }

        tri worktree $wtRepo 'grad-wt' -Path $gradRoot
        $today = Get-Date -Format 'yyyy-MM-dd'
        $wtProjName = "$today-grad-wt"
        tri graduate $wtProjName -Destination $explicitDest -Path $gradRoot
        $gradWtPath = Join-Path $explicitDest 'grad-wt'
        Assert-Equal ([IO.Path]::GetFullPath((Get-Location).Path).TrimEnd('\')) ([IO.Path]::GetFullPath($gradWtPath).TrimEnd('\'))
        Assert-True (Test-Path -LiteralPath (Join-Path $gradWtPath '.git') -PathType Leaf) 'Graduated worktree lost .git file.'
        $insideWt = (& git -C $gradWtPath rev-parse --is-inside-work-tree).Trim()
        Assert-Equal $LASTEXITCODE 0
        Assert-Equal $insideWt 'true'
        & git -C $gradWtPath status --porcelain | Out-Null
        Assert-Equal $LASTEXITCODE 0
        $wtListGrad = @(& git -C $wtRepo worktree list --porcelain | Where-Object { $_ -like 'worktree *' })
        Assert-Equal $wtListGrad.Count 2
        Set-Location -LiteralPath $originalLocation.Path

        # Rejections: existing target collision, missing source, traversal, into itself, usage
        $pCollide = New-TriProject '2026-03-16-collide' -Path $gradRoot
        [void][IO.Directory]::CreateDirectory((Join-Path $explicitDest 'collide'))
        Assert-Throws { Move-TriProject -Name $pCollide.Name -Destination $explicitDest -Path $gradRoot } '*Already exists*'
        Assert-True (Test-Path -LiteralPath $pCollide.FullName) 'Source was altered after rejected collision.'
        Assert-Throws { Move-TriProject -Name '2026-03-16-no-such' -Destination $explicitDest -Path $gradRoot } '*does not exist*'
        Assert-Throws { Move-TriProject -Name '..' -Destination $explicitDest -Path $gradRoot }
        Assert-Throws { Move-TriProject -Name '../escape' -Destination $explicitDest -Path $gradRoot }
        Assert-Throws { Move-TriProject -Name $pCollide.Name -NewName (Join-Path $pCollide.FullName 'nested') -Path $gradRoot } '*into itself*'
        Assert-Throws { tri graduate -Path $gradRoot } '*Usage*'
    }

    Check 'Import-TriProject and tri migrate' {
        $migParent = Join-Path $scratch 'mig-area'
        $migRoot = Join-Path $migParent 'tries'
        $extBase = Join-Path $scratch 'ext-mig'

        # Migrate external folder with historical LastWriteTime (2023-05-06)
        $extLegacy = Join-Path $extBase 'legacy-tool'
        [void][IO.Directory]::CreateDirectory($extLegacy)
        [IO.File]::WriteAllText((Join-Path $extLegacy 'readme.txt'), 'old-project')
        $histDate = New-Object datetime(2023, 5, 6, 12, 0, 0, [DateTimeKind]::Local)
        [IO.Directory]::SetLastWriteTime($extLegacy, $histDate)

        tri migrate $extLegacy -Path $migRoot
        $expectedMig = Join-Path $migRoot '2023-05-06-legacy-tool'
        Assert-Equal ([IO.Path]::GetFullPath((Get-Location).Path).TrimEnd('\')) ([IO.Path]::GetFullPath($expectedMig).TrimEnd('\'))
        Assert-True (-not (Test-Path -LiteralPath $extLegacy)) 'Migrated source folder still exists.'
        Assert-Equal ([IO.File]::ReadAllText((Join-Path $expectedMig 'readme.txt'))) 'old-project'
        $migState = [IO.File]::ReadAllText((Join-Path $migRoot '.tri.json')) | ConvertFrom-Json
        $migKeys = @($migState.Visits.PSObject.Properties | ForEach-Object { $_.Name })
        Assert-True ($migKeys -contains '2023-05-06-legacy-tool') 'Migrated project visit was not recorded.'

        # Migrate with explicit custom name
        $extNamed = Join-Path $extBase 'raw-folder'
        [void][IO.Directory]::CreateDirectory($extNamed)
        $histDate2 = New-Object datetime(2022, 11, 15, 12, 0, 0, [DateTimeKind]::Local)
        [IO.Directory]::SetLastWriteTime($extNamed, $histDate2)
        tri migrate $extNamed 'renamed tool' -Path $migRoot
        $expectedNamedMig = Join-Path $migRoot '2022-11-15-renamed-tool'
        Assert-Equal ([IO.Path]::GetFullPath((Get-Location).Path).TrimEnd('\')) ([IO.Path]::GetFullPath($expectedNamedMig).TrimEnd('\'))

        # Folder already having YYYY-MM-DD- prefix is NOT double-prefixed
        $extDated = Join-Path $extBase '2021-08-09-already-dated'
        [void][IO.Directory]::CreateDirectory($extDated)
        $datedItem = Import-TriProject -SourcePath $extDated -Path $migRoot
        Assert-Equal $datedItem.Name '2021-08-09-already-dated'
        Assert-True (Test-Path -LiteralPath (Join-Path $migRoot '2021-08-09-already-dated')) 'Already-dated migrated folder missing.'
        Assert-True (-not (Test-Path -LiteralPath $extDated)) 'Already-dated source still exists.'

        # CWD inside migrated folder updates cleanly
        $extCwd = Join-Path $extBase '2024-02-03-cwd-mig'
        $extCwdSub = Join-Path $extCwd 'inner\leaf'
        [void][IO.Directory]::CreateDirectory($extCwdSub)
        Set-Location -LiteralPath $extCwdSub
        [Environment]::CurrentDirectory = $extCwdSub
        Import-TriProject -SourcePath $extCwd -Path $migRoot | Out-Null
        $expectedMigSub = Join-Path $migRoot '2024-02-03-cwd-mig\inner\leaf'
        Assert-Equal ([IO.Path]::GetFullPath((Get-Location).Path).TrimEnd('\')) ([IO.Path]::GetFullPath($expectedMigSub).TrimEnd('\'))
        Assert-Equal ([IO.Path]::GetFullPath([Environment]::CurrentDirectory).TrimEnd('\')) ([IO.Path]::GetFullPath($expectedMigSub).TrimEnd('\'))
        Set-Location -LiteralPath $originalLocation.Path
        [Environment]::CurrentDirectory = $originalProcessDir

        # Rejections: $root itself, ancestor of $root, already-direct child of $root, collision, usage
        Assert-Throws { Import-TriProject -SourcePath $migRoot -Path $migRoot } '*into itself*'
        Assert-Throws { Import-TriProject -SourcePath $migParent -Path $migRoot } '*ancestor*'
        Assert-Throws { Import-TriProject -SourcePath (Join-Path $migRoot '2021-08-09-already-dated') -Path $migRoot } '*already inside*'
        $extDup = Join-Path $extBase '2021-08-09-already-dated'
        [void][IO.Directory]::CreateDirectory($extDup)
        Assert-Throws { Import-TriProject -SourcePath $extDup -Path $migRoot } '*Already exists*'
        Assert-Throws { tri migrate -Path $migRoot } '*Usage*'
    }

    Check 'tri . non-Git graceful fallback preserves Git worktree contract' {
        $dotRoot = Join-Path $scratch 'dot-fallback-root'
        $plainDir = Join-Path $scratch 'plain-idea'
        [void][IO.Directory]::CreateDirectory($plainDir)
        $today = Get-Date -Format 'yyyy-MM-dd'

        # Non-Git directory: tri . creates YYYY-MM-DD-<dir-name> and enters it
        Set-Location -LiteralPath $plainDir
        tri . -Path $dotRoot
        $expectedPlain = Join-Path $dotRoot "$today-plain-idea"
        Assert-Equal ([IO.Path]::GetFullPath((Get-Location).Path).TrimEnd('\')) ([IO.Path]::GetFullPath($expectedPlain).TrimEnd('\'))
        Assert-True (-not (Test-Path -LiteralPath (Join-Path $expectedPlain '.git'))) 'Non-Git fallback should not create a .git entry.'

        # Non-Git directory with explicit custom name
        Set-Location -LiteralPath $plainDir
        tri . custom-name -Path $dotRoot
        $expectedCustom = Join-Path $dotRoot "$today-custom-name"
        Assert-Equal ([IO.Path]::GetFullPath((Get-Location).Path).TrimEnd('\')) ([IO.Path]::GetFullPath($expectedCustom).TrimEnd('\'))
        Assert-True (-not (Test-Path -LiteralPath (Join-Path $expectedCustom '.git'))) 'Non-Git fallback custom name should not create a .git entry.'

        # Real Git repo: tri . still creates a linked detached worktree
        $realRepo = Join-Path $scratch 'dot-real-repo'
        [void][IO.Directory]::CreateDirectory($realRepo)
        & git init --quiet $realRepo
        [IO.File]::WriteAllText((Join-Path $realRepo 'main.txt'), 'repo')
        & git -C $realRepo add -- main.txt
        & git -C $realRepo -c user.name=TriTests -c user.email=tri@example.invalid -c commit.gpgSign=false commit --quiet -m initial
        if ($LASTEXITCODE -ne 0) { throw 'Cannot create tri . Git fixture.' }

        Set-Location -LiteralPath $realRepo
        tri . -Path $dotRoot
        $expectedWt = Join-Path $dotRoot "$today-dot-real-repo"
        Assert-Equal ([IO.Path]::GetFullPath((Get-Location).Path).TrimEnd('\')) ([IO.Path]::GetFullPath($expectedWt).TrimEnd('\'))
        Assert-True (Test-Path -LiteralPath (Join-Path $expectedWt '.git') -PathType Leaf) 'Git repo tri . did not create a linked worktree.'
        & git -C $expectedWt symbolic-ref -q HEAD | Out-Null
        Assert-Equal $LASTEXITCODE 1

        # Explicit tri worktree on non-Git directory still fails with Git error
        $before = (Get-Location).Path
        Assert-Throws { tri worktree $plainDir 'must-fail' -Path $dotRoot } '*Git failed*'
        Assert-Equal (Get-Location).Path $before
    }

    Check 'Engine.MoveDirectorySafe and Engine.ValidateGraduateTarget' {
        # MoveDirectorySafe: same-volume move preserves nested files including read-only files
        $mdsBase = Join-Path $scratch 'move-dir-safe'
        $mdsSrc = Join-Path $mdsBase 'src-dir'
        $mdsNested = Join-Path $mdsSrc 'a\b'
        [void][IO.Directory]::CreateDirectory($mdsNested)
        $normalFile = Join-Path $mdsNested 'normal.txt'
        $roFile = Join-Path $mdsSrc 'a\readonly.txt'
        [IO.File]::WriteAllText($normalFile, 'nested-content')
        [IO.File]::WriteAllText($roFile, 'ro-content')
        [IO.File]::SetAttributes($roFile, ([IO.File]::GetAttributes($roFile) -bor [IO.FileAttributes]::ReadOnly))

        $mdsDst = Join-Path $mdsBase 'dst-parent\moved-dir'
        [TriV1.Engine]::MoveDirectorySafe($mdsSrc, $mdsDst)
        Assert-True (-not (Test-Path -LiteralPath $mdsSrc)) 'MoveDirectorySafe left source directory behind.'
        Assert-Equal ([IO.File]::ReadAllText((Join-Path $mdsDst 'a\b\normal.txt'))) 'nested-content'
        $movedRo = Join-Path $mdsDst 'a\readonly.txt'
        Assert-Equal ([IO.File]::ReadAllText($movedRo)) 'ro-content'
        Assert-True ((([IO.File]::GetAttributes($movedRo)) -band [IO.FileAttributes]::ReadOnly) -ne 0) 'ReadOnly attribute was not preserved.'

        # MoveDirectorySafe rejections: destination inside source, same path, existing destination, missing source
        Assert-Throws { [TriV1.Engine]::MoveDirectorySafe($mdsDst, (Join-Path $mdsDst 'inside')) } '*inside the source*'
        Assert-Throws { [TriV1.Engine]::MoveDirectorySafe($mdsDst, $mdsDst) } '*same as source*'
        $existingDir = Join-Path $mdsBase 'already-dir'
        [void][IO.Directory]::CreateDirectory($existingDir)
        Assert-Throws { [TriV1.Engine]::MoveDirectorySafe($mdsDst, $existingDir) } '*already exists*'
        $existingFile = Join-Path $mdsBase 'already-file.txt'
        [IO.File]::WriteAllText($existingFile, 'x')
        Assert-Throws { [TriV1.Engine]::MoveDirectorySafe($mdsDst, $existingFile) } '*already exists*'
        Assert-Throws { [TriV1.Engine]::MoveDirectorySafe((Join-Path $mdsBase 'missing-src'), (Join-Path $mdsBase 'missing-dst')) } '*not found*'

        # ValidateGraduateTarget
        $valRoot = Join-Path $scratch 'validate-grad-root'
        [void][IO.Directory]::CreateDirectory($valRoot)
        $existingGradDir = Join-Path $valRoot 'taken-dir'
        [void][IO.Directory]::CreateDirectory($existingGradDir)
        $existingGradFile = Join-Path $valRoot 'taken-file'
        [IO.File]::WriteAllText($existingGradFile, 'f')

        [string]$resolved = $null
        [string]$err = $null
        Assert-True ([TriV1.Engine]::ValidateGraduateTarget('my cool app', $valRoot, [ref]$resolved, [ref]$err)) "Expected valid slug, got error: $err"
        Assert-Equal $resolved 'my-cool-app'
        Assert-True ([string]::IsNullOrEmpty($err)) "Expected empty error, got: $err"

        $validAbs = Join-Path $valRoot 'sub\fresh-target'
        Assert-True ([TriV1.Engine]::ValidateGraduateTarget($validAbs, $valRoot, [ref]$resolved, [ref]$err)) "Expected valid absolute path, got error: $err"
        Assert-Equal $resolved $validAbs
        Assert-True ([string]::IsNullOrEmpty($err)) "Expected empty error, got: $err"

        # Collision rejections (relative dir, relative file, absolute dir)
        Assert-True (-not [TriV1.Engine]::ValidateGraduateTarget('taken-dir', $valRoot, [ref]$resolved, [ref]$err)) 'Expected collision error for existing relative dir.'
        Assert-True ($err -like '*already exists*') "Unexpected collision error: $err"
        Assert-True (-not [TriV1.Engine]::ValidateGraduateTarget('taken-file', $valRoot, [ref]$resolved, [ref]$err)) 'Expected collision error for existing relative file.'
        Assert-True ($err -like '*already exists*') "Unexpected file collision error: $err"
        Assert-True (-not [TriV1.Engine]::ValidateGraduateTarget($existingGradDir, $valRoot, [ref]$resolved, [ref]$err)) 'Expected collision error for existing absolute dir.'
        Assert-True ($err -like '*already exists*') "Unexpected absolute collision error: $err"

        # Empty, invalid filename chars, reserved Windows device names, >120 chars, invalid absolute paths
        Assert-True (-not [TriV1.Engine]::ValidateGraduateTarget('   ', $valRoot, [ref]$resolved, [ref]$err)) 'Expected empty input rejection.'
        foreach ($badSlug in @('.', '..', 'trailing.', 'bad:name', 'a*b', 'a?b', 'a/b', 'a\b', 'CON', 'NUL.txt', 'LPT1', ('x' * 121))) {
            Assert-True (-not [TriV1.Engine]::ValidateGraduateTarget($badSlug, $valRoot, [ref]$resolved, [ref]$err)) "Expected rejection for slug '$badSlug'."
            Assert-True (-not [string]::IsNullOrWhiteSpace($err)) "Expected error message for slug '$badSlug'."
        }
        foreach ($badAbs in @('C:\', (Join-Path $valRoot '..\escape'), (Join-Path $valRoot 'CON\sub'), (Join-Path $valRoot 'bad*leaf'))) {
            Assert-True (-not [TriV1.Engine]::ValidateGraduateTarget($badAbs, $valRoot, [ref]$resolved, [ref]$err)) "Expected rejection for absolute path '$badAbs'."
            Assert-True (-not [string]::IsNullOrWhiteSpace($err)) "Expected error message for absolute path '$badAbs'."
        }
    }

    Check 'Rename-TriProject preserves linked Git worktrees (normal and case-only)' {
        $wtRenRoot = Join-Path $scratch 'wt-rename-root'
        $wtRenRepo = Join-Path $scratch 'wt-rename-repo'
        [void][IO.Directory]::CreateDirectory($wtRenRepo)
        & git init --quiet $wtRenRepo
        [IO.File]::WriteAllText((Join-Path $wtRenRepo 'file.txt'), 'wt-rename')
        & git -C $wtRenRepo add -- file.txt
        & git -C $wtRenRepo -c user.name=TriTests -c user.email=tri@example.invalid -c commit.gpgSign=false commit --quiet -m initial
        if ($LASTEXITCODE -ne 0) { throw 'Cannot create worktree rename Git fixture.' }

        $today = Get-Date -Format 'yyyy-MM-dd'
        tri worktree $wtRenRepo 'wt-rename-orig' -Path $wtRenRoot
        Set-Location -LiteralPath $originalLocation.Path

        # Normal rename of linked worktree
        $renamed = Rename-TriProject -Name "$today-wt-rename-orig" -NewName 'wt-rename-moved' -Path $wtRenRoot
        $renamedPath = [IO.Path]::GetFullPath($renamed.FullName).TrimEnd('\')
        Assert-Equal $renamed.Name "$today-wt-rename-moved"
        & git -C $wtRenRepo worktree prune
        Assert-Equal $LASTEXITCODE 0
        Assert-True (Test-Path -LiteralPath (Join-Path $renamedPath '.git') -PathType Leaf) 'Renamed worktree missing .git file.'
        Assert-Equal ((& git -C $renamedPath rev-parse --is-inside-work-tree).Trim()) 'true'
        Assert-Equal $LASTEXITCODE 0
        & git -C $renamedPath status --porcelain | Out-Null
        Assert-Equal $LASTEXITCODE 0
        $wtPaths = @(& git -C $wtRenRepo worktree list --porcelain | Where-Object { $_ -like 'worktree *' } | ForEach-Object {
            [IO.Path]::GetFullPath(($_ -replace '^worktree ', '')).TrimEnd('\')
        })
        Assert-Equal $wtPaths.Count 2
        Assert-True (@($wtPaths | Where-Object { $_ -ieq $renamedPath }).Count -eq 1) "Renamed worktree path not listed by git worktree list: $($wtPaths -join ', ')"

        # Case-only rename of linked worktree
        $caseRenamed = Rename-TriProject -Name "$today-wt-rename-moved" -NewName 'Wt-Rename-Moved' -Path $wtRenRoot
        $caseRenamedPath = [IO.Path]::GetFullPath($caseRenamed.FullName).TrimEnd('\')
        $diskNames = @(Get-ChildItem -LiteralPath $wtRenRoot -Directory | ForEach-Object { $_.Name })
        Assert-True ($diskNames -ccontains "$today-Wt-Rename-Moved") "Case-only worktree rename did not update disk casing. Found: $($diskNames -join ', ')"
        & git -C $wtRenRepo worktree prune
        Assert-Equal $LASTEXITCODE 0
        Assert-True (Test-Path -LiteralPath (Join-Path $caseRenamedPath '.git') -PathType Leaf) 'Case-renamed worktree missing .git file.'
        Assert-Equal ((& git -C $caseRenamedPath rev-parse --is-inside-work-tree).Trim()) 'true'
        Assert-Equal $LASTEXITCODE 0
        & git -C $caseRenamedPath status --porcelain | Out-Null
        Assert-Equal $LASTEXITCODE 0
        $wtPathsCase = @(& git -C $wtRenRepo worktree list --porcelain | Where-Object { $_ -like 'worktree *' } | ForEach-Object {
            [IO.Path]::GetFullPath(($_ -replace '^worktree ', '')).TrimEnd('\')
        })
        Assert-Equal $wtPathsCase.Count 2
        Assert-True (@($wtPathsCase | Where-Object { $_ -ieq $caseRenamedPath }).Count -eq 1) "Case-renamed worktree path not listed by git worktree list: $($wtPathsCase -join ', ')"
    }

    Check 'graduate path validation alignment (ValidateGraduateTarget 4/5-arg and Move-TriProject)' {
        $alignRoot = Join-Path $scratch 'grad-align-root'
        $alignDest = Join-Path $scratch 'grad-align-dest'
        [void][IO.Directory]::CreateDirectory($alignDest)
        $alignSrc = New-TriProject '2026-04-01-align-src' -Path $alignRoot

        [string]$resolved = $null
        [string]$err = $null

        # Drive-relative, root-relative, UNC share root, and .tri / .tri.* reserved names rejected identically
        $badTargets = @(
            'C:foo',
            '\foo',
            '/foo',
            '\\server\share',
            '.tri',
            (Join-Path $alignDest '.tri'),
            '.tri.bad',
            (Join-Path $alignDest '.tri.bad')
        )
        foreach ($bad in $badTargets) {
            Assert-True (-not [TriV1.Engine]::ValidateGraduateTarget($bad, $alignDest, [ref]$resolved, [ref]$err)) "Expected 4-arg ValidateGraduateTarget to reject '$bad'."
            Assert-True (-not [string]::IsNullOrWhiteSpace($err)) "Expected 4-arg error message for '$bad'."
            Assert-True (-not [TriV1.Engine]::ValidateGraduateTarget($bad, $alignDest, $alignSrc.FullName, [ref]$resolved, [ref]$err)) "Expected 5-arg ValidateGraduateTarget to reject '$bad'."
            Assert-True (-not [string]::IsNullOrWhiteSpace($err)) "Expected 5-arg error message for '$bad'."
            Assert-Throws { Move-TriProject -Name $alignSrc.Name -NewName $bad -Destination $alignDest -Path $alignRoot }
        }

        # Target same as source or inside source rejected by 5-arg ValidateGraduateTarget and Move-TriProject
        Assert-True (-not [TriV1.Engine]::ValidateGraduateTarget($alignSrc.FullName, $alignDest, $alignSrc.FullName, [ref]$resolved, [ref]$err)) 'Expected 5-arg rejection when target equals source.'
        Assert-True ($err -like '*same as the source*') "Unexpected same-as-source error: $err"

        $insideAbs = Join-Path $alignSrc.FullName 'child'
        Assert-True (-not [TriV1.Engine]::ValidateGraduateTarget($insideAbs, $alignDest, $alignSrc.FullName, [ref]$resolved, [ref]$err)) 'Expected 5-arg rejection when absolute target is inside source.'
        Assert-True ($err -like '*inside the source*') "Unexpected inside-source absolute error: $err"

        Assert-True (-not [TriV1.Engine]::ValidateGraduateTarget('child', $alignSrc.FullName, $alignSrc.FullName, [ref]$resolved, [ref]$err)) 'Expected 5-arg rejection when relative target resolves inside source.'
        Assert-True ($err -like '*inside the source*') "Unexpected inside-source relative error: $err"

        Assert-Throws { Move-TriProject -Name $alignSrc.Name -NewName $insideAbs -Destination $alignDest -Path $alignRoot } '*into itself*'
        Assert-Throws { Move-TriProject -Name $alignSrc.Name -NewName 'child' -Destination $alignSrc.FullName -Path $alignRoot } '*into itself*'

        # ValidateGraduateTarget expands ~/... cleanly to a normalized full path (4-arg & 5-arg)
        $uniqueLeaf = 'tri-tilde-test-' + [guid]::NewGuid().ToString('N')
        $tildeInput = "~/$uniqueLeaf/nested"
        $expectedExpanded = [IO.Path]::GetFullPath((Join-Path ([Environment]::GetFolderPath('UserProfile')) "$uniqueLeaf\nested")).TrimEnd('\')

        Assert-True ([TriV1.Engine]::ValidateGraduateTarget($tildeInput, $alignDest, [ref]$resolved, [ref]$err)) "Expected 4-arg ValidateGraduateTarget to accept '$tildeInput', got: $err"
        Assert-Equal $resolved $expectedExpanded
        Assert-True ([string]::IsNullOrEmpty($err)) "Expected empty 4-arg error for '$tildeInput', got: $err"

        Assert-True ([TriV1.Engine]::ValidateGraduateTarget($tildeInput, $alignDest, $alignSrc.FullName, [ref]$resolved, [ref]$err)) "Expected 5-arg ValidateGraduateTarget to accept '$tildeInput', got: $err"
        Assert-Equal $resolved $expectedExpanded
        Assert-True ([string]::IsNullOrEmpty($err)) "Expected empty 5-arg error for '$tildeInput', got: $err"

        Assert-True (Test-Path -LiteralPath $alignSrc.FullName) 'Source project should remain untouched after validation rejections.'
    }

    Check 'hidden directory rename, graduate, and migrate return DirectoryInfo under StrictMode 2.0' {
        $hiddenRoot = Join-Path $scratch 'hidden-ops-root'
        $hiddenGradDest = Join-Path $scratch 'hidden-grad-dest'
        $hiddenExtBase = Join-Path $scratch 'hidden-ext'

        # Hidden directory rename
        $hRen = New-TriProject '2026-05-01-hidden-ren' -Path $hiddenRoot
        [IO.File]::SetAttributes($hRen.FullName, ([IO.File]::GetAttributes($hRen.FullName) -bor [IO.FileAttributes]::Hidden))
        $renamed = Rename-TriProject -Name $hRen.Name -NewName 'hidden-renamed' -Path $hiddenRoot
        Assert-True ($null -ne $renamed) 'Rename-TriProject returned null for hidden directory.'
        Assert-True ($renamed -is [IO.DirectoryInfo]) 'Rename-TriProject did not return DirectoryInfo for hidden directory.'
        Assert-Equal $renamed.Name '2026-05-01-hidden-renamed'
        Assert-True ([IO.Directory]::Exists($renamed.FullName)) 'Renamed hidden directory missing on disk.'

        # Hidden directory graduate
        $graduated = Move-TriProject -Name $renamed.Name -Destination $hiddenGradDest -Path $hiddenRoot
        Assert-True ($null -ne $graduated) 'Move-TriProject returned null for hidden directory.'
        Assert-True ($graduated -is [IO.DirectoryInfo]) 'Move-TriProject did not return DirectoryInfo for hidden directory.'
        Assert-Equal $graduated.Name 'hidden-renamed'
        Assert-True ([IO.Directory]::Exists($graduated.FullName)) 'Graduated hidden directory missing on disk.'

        # Hidden directory migrate
        $hMigSrc = Join-Path $hiddenExtBase '2024-06-07-hidden-mig'
        [void][IO.Directory]::CreateDirectory($hMigSrc)
        [IO.File]::SetAttributes($hMigSrc, ([IO.File]::GetAttributes($hMigSrc) -bor [IO.FileAttributes]::Hidden))
        $migrated = Import-TriProject -SourcePath $hMigSrc -Path $hiddenRoot
        Assert-True ($null -ne $migrated) 'Import-TriProject returned null for hidden directory.'
        Assert-True ($migrated -is [IO.DirectoryInfo]) 'Import-TriProject did not return DirectoryInfo for hidden directory.'
        Assert-Equal $migrated.Name '2024-06-07-hidden-mig'
        Assert-True ([IO.Directory]::Exists($migrated.FullName)) 'Migrated hidden directory missing on disk.'
    }

    Check 'non-interactive exact full-name wins over same-slug dated project' {
        $exactRoot = Join-Path $scratch 'exact-full-vs-dated'
        [void][IO.Directory]::CreateDirectory((Join-Path $exactRoot 'api'))
        [void][IO.Directory]::CreateDirectory((Join-Path $exactRoot '2026-12-01-api'))
        tri cd api -NonInteractive -Path $exactRoot | Out-Null
        Assert-Equal (Split-Path -Leaf (Get-Location).Path) 'api'
        tri cd '2026-12-01-api' -NonInteractive -Path $exactRoot | Out-Null
        Assert-Equal (Split-Path -Leaf (Get-Location).Path) '2026-12-01-api'
    }
} finally {
    Set-Location -LiteralPath $originalLocation.Path
    [Environment]::CurrentDirectory = $originalProcessDir
    $env:TRI_PATH = $originalTriPath
    $env:TRI_GRADUATE_PATH = $originalTriGraduatePath
    # Only remove the unique fixture root, after verifying its resolved boundary.
    $resolvedScratch = [IO.Path]::GetFullPath($scratch)
    $tempRoot = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\') + '\'
    if (-not $resolvedScratch.StartsWith($tempRoot, [StringComparison]::OrdinalIgnoreCase) -or
        (Split-Path -Leaf $resolvedScratch) -notmatch '^tri-tests-[a-f0-9]{32}$') { throw "Unsafe fixture cleanup path: $resolvedScratch" }
    Remove-Item -LiteralPath $resolvedScratch -Recurse -Force
}
Write-Host "Results: $script:Passed passed, $script:Failed failed (PowerShell $($PSVersionTable.PSVersion))."
if ($script:Failed -gt 0) { exit 1 }
