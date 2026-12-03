[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0
$moduleManifest = Join-Path $PSScriptRoot '../Tri/Tri.psd1'
$expectedVersion = (Test-ModuleManifest ([WildcardPattern]::Escape($moduleManifest))).Version.ToString()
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
    $a = @(if ($null -ne $Actual) { $Actual })
    $e = @(if ($null -ne $Expected) { $Expected })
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
        Assert-Equal (tri --version) "tri $expectedVersion"
        Assert-Equal (tri version) "tri $expectedVersion"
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
        Assert-Throws { New-TriProject ('x' * 121) } '*max 120*'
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
        Assert-Equal ([TriV2.Engine]::DisplayWidth('中文')) 4
        Assert-Equal ([TriV2.Engine]::DisplayWidth('hello')) 5
        Assert-Equal ([TriV2.Engine]::DisplayWidth("e$([char]0x301)")) 1
    }
    Check '5000 projects can be ranked without invoking filesystem commands' {
        $items = New-Object 'System.Collections.Generic.List[TriV2.Item]'
        for ($i = 0; $i -lt 5000; $i++) {
            $item = New-Object TriV2.Item
            $item.Name = "2020-01-01-project-$i"
            $item.LastUsed = [datetime]::UtcNow
            $items.Add($item)
        }
        $watch = [Diagnostics.Stopwatch]::StartNew()
        $ranked = [TriV2.Engine]::Rank($items.ToArray(), 'prj')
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
        $a = New-Object TriV2.Item
        $a.Name = '2026-01-01-a-very-long-experiment-api'
        $a.LastUsed = $stamp
        $x = New-Object TriV2.Item
        $x.Name = '2026-01-01-x-very-long-experiment-api'
        $x.LastUsed = $stamp

        $ranked = [TriV2.Engine]::Rank(@($a, $x), 'api')
        Assert-Equal $ranked.Length 2
        Assert-ArrayEqual $ranked[0].MatchedIndices @(34, 35, 36)
        Assert-ArrayEqual $ranked[1].MatchedIndices @(34, 35, 36)
        Assert-True ([math]::Abs($ranked[0].Score - $ranked[1].Score) -lt 1e-9) "Expected equal scores, got $($ranked[0].Score) vs $($ranked[1].Score)."

        $spaced = New-Object TriV2.Item
        $spaced.Name = '2026-01-01-foo  bar'
        $spaced.LastUsed = $stamp
        $spacedRanked = [TriV2.Engine]::Rank(@($spaced), 'foo bar')
        Assert-Equal $spacedRanked.Length 1
        Assert-ArrayEqual $spacedRanked[0].MatchedIndices @(11, 12, 13, 14, 16, 17, 18)

        $emptyRanked = [TriV2.Engine]::Rank(@($spaced), '')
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
        $engineDir = Join-Path $moduleDir 'Engine'
        . (Join-Path $moduleDir 'Private\EngineCache.ps1')
        $sourceFiles = @(Get-TriEngineSourceFiles -EngineDir $engineDir)
        Assert-True ($sourceFiles.Count -ge 6) "Expected modular Engine\*.cs files in '$engineDir'."
        $hash = Get-TriEngineHash -SourceFiles $sourceFiles
        $runtimeTag = Get-TriRuntimeTag
        Assert-True ($runtimeTag -match '^(netcore|netfx)\d+$') "Unexpected runtime tag format: $runtimeTag"
        $dllName = "Tri.Engine.$runtimeTag.$hash.dll"
        $bundledDll = Join-Path $moduleDir "bin\$dllName"
        $cacheDll = Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) "Tri\cache\$dllName"

        $foundOnDisk = [IO.File]::Exists($bundledDll) -or [IO.File]::Exists($cacheDll)
        Assert-True $foundOnDisk "Expected precompiled DLL '$dllName' in '$bundledDll' or '$cacheDll'."

        $loadedLoc = [TriV2.Engine].Assembly.Location
        Assert-True (-not [string]::IsNullOrWhiteSpace($loadedLoc)) 'Engine assembly was not loaded from disk.'
        Assert-Equal ([IO.Path]::GetFileName($loadedLoc).ToLowerInvariant()) $dllName.ToLowerInvariant()

        $hostExe = (Get-Process -Id $PID).MainModule.FileName
        $resolvedManifest = [IO.Path]::GetFullPath($moduleManifest)
        $subCmd = "& { `$ErrorActionPreference='Stop'; Import-Module '$($resolvedManifest.Replace("'", "''"))' -Force; Get-TriProject -Path '$($root.Replace("'", "''"))' | Out-Null; [TriV2.Engine].Assembly.Location }"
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
        tri rm $viaRm.Name -Path $rmRoot -Force
        Assert-True (-not (Test-Path -LiteralPath $viaRm.FullName)) 'tri rm did not delete directory.'
        $state = [IO.File]::ReadAllText((Join-Path $rmRoot '.tri.json')) | ConvertFrom-Json
        $keys = @($state.Visits.PSObject.Properties | ForEach-Object { $_.Name })
        Assert-True ($keys -notcontains $viaRm.Name) 'Removed project still in .tri.json.'
        Assert-True ($keys -contains $keep.Name) 'Surviving project missing from .tri.json.'

        # tri delete works identically
        tri delete $viaDel.Name -Path $rmRoot -Force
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
        tri delete $junctionName -Path $rmRoot -Force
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
        Assert-Throws { Rename-TriProject -Name '2020-01-02-Demo' -NewName '2020-01-02-Demo' -Path $mvRoot } '*must differ*'
        Assert-Throws { Rename-TriProject -Name '2020-01-02-Demo' -NewName 'Demo' -Path $mvRoot } '*must differ*'
        New-TriProject '2020-01-02-collision' -Path $mvRoot | Out-Null
        Assert-Throws { Rename-TriProject -Name '2020-01-02-Demo' -NewName 'collision' -Path $mvRoot } '*Already exists*'
        foreach ($bad in @('bad:name', '../escape', 'a/b', 'CON', 'trailing.', 'a*b')) {
            Assert-Throws { Rename-TriProject -Name '2020-01-02-Demo' -NewName $bad -Path $mvRoot }
        }
        Assert-Throws { Rename-TriProject -Name '2020-01-02-Demo' -NewName ('z' * 121) -Path $mvRoot } '*max 120*'
        Assert-Throws { Rename-TriProject -Name '2020-01-02-Demo' -NewName ('2020-01-02-' + ('z' * 121)) -Path $mvRoot } '*max 120*'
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
            $expectedDest = Join-Path $gitRoot "$today-octocat-hello-world-pr-42"
            Assert-Equal $prItem.Name "$today-octocat-hello-world-pr-42"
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
        $loaded = [TriV2.Engine]::LoadItems($scaleRoot, $visits)
        $ranked = [TriV2.Engine]::Rank($loaded, 'prj')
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
        $buf = New-Object TriV2.LineBuffer('hello world')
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
        Assert-Throws { Move-TriProject -Name $pCollide.Name -NewName (Join-Path $pCollide.FullName 'nested') -Path $gradRoot } '*inside the source*'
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
        [TriV2.Engine]::MoveDirectorySafe($mdsSrc, $mdsDst)
        Assert-True (-not (Test-Path -LiteralPath $mdsSrc)) 'MoveDirectorySafe left source directory behind.'
        Assert-Equal ([IO.File]::ReadAllText((Join-Path $mdsDst 'a\b\normal.txt'))) 'nested-content'
        $movedRo = Join-Path $mdsDst 'a\readonly.txt'
        Assert-Equal ([IO.File]::ReadAllText($movedRo)) 'ro-content'
        Assert-True ((([IO.File]::GetAttributes($movedRo)) -band [IO.FileAttributes]::ReadOnly) -ne 0) 'ReadOnly attribute was not preserved.'

        # MoveDirectorySafe rejections: destination inside source, same path, existing destination, missing source
        Assert-Throws { [TriV2.Engine]::MoveDirectorySafe($mdsDst, (Join-Path $mdsDst 'inside')) } '*inside the source*'
        Assert-Throws { [TriV2.Engine]::MoveDirectorySafe($mdsDst, $mdsDst) } '*same as source*'
        $existingDir = Join-Path $mdsBase 'already-dir'
        [void][IO.Directory]::CreateDirectory($existingDir)
        Assert-Throws { [TriV2.Engine]::MoveDirectorySafe($mdsDst, $existingDir) } '*already exists*'
        $existingFile = Join-Path $mdsBase 'already-file.txt'
        [IO.File]::WriteAllText($existingFile, 'x')
        Assert-Throws { [TriV2.Engine]::MoveDirectorySafe($mdsDst, $existingFile) } '*already exists*'
        Assert-Throws { [TriV2.Engine]::MoveDirectorySafe((Join-Path $mdsBase 'missing-src'), (Join-Path $mdsBase 'missing-dst')) } '*not found*'

        # ValidateGraduateTarget
        $valRoot = Join-Path $scratch 'validate-grad-root'
        [void][IO.Directory]::CreateDirectory($valRoot)
        $existingGradDir = Join-Path $valRoot 'taken-dir'
        [void][IO.Directory]::CreateDirectory($existingGradDir)
        $existingGradFile = Join-Path $valRoot 'taken-file'
        [IO.File]::WriteAllText($existingGradFile, 'f')

        [string]$resolved = $null
        [string]$err = $null
        Assert-True ([TriV2.Engine]::ValidateGraduateTarget('my cool app', $valRoot, [ref]$resolved, [ref]$err)) "Expected valid slug, got error: $err"
        Assert-Equal $resolved 'my-cool-app'
        Assert-True ([string]::IsNullOrEmpty($err)) "Expected empty error, got: $err"

        $validAbs = Join-Path $valRoot 'sub\fresh-target'
        Assert-True ([TriV2.Engine]::ValidateGraduateTarget($validAbs, $valRoot, [ref]$resolved, [ref]$err)) "Expected valid absolute path, got error: $err"
        Assert-Equal $resolved $validAbs
        Assert-True ([string]::IsNullOrEmpty($err)) "Expected empty error, got: $err"

        # Collision rejections (relative dir, relative file, absolute dir)
        Assert-True (-not [TriV2.Engine]::ValidateGraduateTarget('taken-dir', $valRoot, [ref]$resolved, [ref]$err)) 'Expected collision error for existing relative dir.'
        Assert-True ($err -like '*already exists*') "Unexpected collision error: $err"
        Assert-True (-not [TriV2.Engine]::ValidateGraduateTarget('taken-file', $valRoot, [ref]$resolved, [ref]$err)) 'Expected collision error for existing relative file.'
        Assert-True ($err -like '*already exists*') "Unexpected file collision error: $err"
        Assert-True (-not [TriV2.Engine]::ValidateGraduateTarget($existingGradDir, $valRoot, [ref]$resolved, [ref]$err)) 'Expected collision error for existing absolute dir.'
        Assert-True ($err -like '*already exists*') "Unexpected absolute collision error: $err"

        # Empty, invalid filename chars, reserved Windows device names, >120 chars, invalid absolute paths
        Assert-True (-not [TriV2.Engine]::ValidateGraduateTarget('   ', $valRoot, [ref]$resolved, [ref]$err)) 'Expected empty input rejection.'
        foreach ($badSlug in @('.', '..', 'trailing.', 'bad:name', 'a*b', 'a?b', 'CON', 'NUL.txt', 'LPT1', ('x' * 121))) {
            Assert-True (-not [TriV2.Engine]::ValidateGraduateTarget($badSlug, $valRoot, [ref]$resolved, [ref]$err)) "Expected rejection for slug '$badSlug'."
            Assert-True (-not [string]::IsNullOrWhiteSpace($err)) "Expected error message for slug '$badSlug'."
        }

        # Safe relative subdirectories: positive & negative assertions + end-to-end tri grad
        Assert-True ([TriV2.Engine]::ValidateGraduateTarget('work/api-gateway', $valRoot, [ref]$resolved, [ref]$err)) "Expected valid relative subdir 'work/api-gateway', got error: $err"
        Assert-Equal $resolved 'work\api-gateway'
        Assert-True ([string]::IsNullOrEmpty($err)) "Expected empty error, got: $err"

        Assert-True ([TriV2.Engine]::ValidateGraduateTarget('team work/api gateway', $valRoot, [ref]$resolved, [ref]$err)) "Expected valid relative subdir 'team work/api gateway', got error: $err"
        Assert-Equal $resolved 'team-work\api-gateway'
        Assert-True ([string]::IsNullOrEmpty($err)) "Expected empty error, got: $err"

        $workParentDir = Join-Path $valRoot 'work'
        [void][IO.Directory]::CreateDirectory($workParentDir)
        [IO.File]::WriteAllText((Join-Path $workParentDir 'file-parent'), 'blocking-file')
        foreach ($badRelSub in @('../escape', 'work/../escape', 'work//empty', 'work/', 'work/CON', 'work/.tri', 'work/file-parent/child')) {
            Assert-True (-not [TriV2.Engine]::ValidateGraduateTarget($badRelSub, $valRoot, [ref]$resolved, [ref]$err)) "Expected rejection for relative subdir '$badRelSub'."
            Assert-True (-not [string]::IsNullOrWhiteSpace($err)) "Expected error message for relative subdir '$badRelSub'."
        }

        $relGradRoot = Join-Path $scratch 'rel-grad-src-root'
        $relGradProj = New-TriProject '2026-03-20-rel-sub-exp' -Path $relGradRoot
        [IO.File]::WriteAllText((Join-Path $relGradProj.FullName 'sub.txt'), 'rel-grad-ok')
        tri grad $relGradProj.Name 'work/grad-sub' -Destination $valRoot -Path $relGradRoot
        $expectedRelGradDest = Join-Path $valRoot 'work\grad-sub'
        Assert-Equal ([IO.Path]::GetFullPath((Get-Location).Path).TrimEnd('\')) ([IO.Path]::GetFullPath($expectedRelGradDest).TrimEnd('\'))
        Assert-True (-not (Test-Path -LiteralPath $relGradProj.FullName)) 'Source remained after relative subdir tri grad.'
        Assert-Equal ([IO.File]::ReadAllText((Join-Path $expectedRelGradDest 'sub.txt'))) 'rel-grad-ok'
        Set-Location -LiteralPath $originalLocation.Path
        [Environment]::CurrentDirectory = $originalProcessDir

        foreach ($badAbs in @('C:\', (Join-Path $valRoot '..\escape'), (Join-Path $valRoot 'CON\sub'), (Join-Path $valRoot 'bad*leaf'))) {
            Assert-True (-not [TriV2.Engine]::ValidateGraduateTarget($badAbs, $valRoot, [ref]$resolved, [ref]$err)) "Expected rejection for absolute path '$badAbs'."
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
            '\\?\C:\tri-ext-path',
            '\\.\C:\tri-dev-path',
            '//?/C:/tri-ext-fwd',
            '~/C:/projects/foo',
            '~//evil/path',
            '.tri',
            (Join-Path $alignDest '.tri'),
            '.tri.bad',
            (Join-Path $alignDest '.tri.bad')
        )
        foreach ($bad in $badTargets) {
            Assert-True (-not [TriV2.Engine]::ValidateGraduateTarget($bad, $alignDest, [ref]$resolved, [ref]$err)) "Expected 4-arg ValidateGraduateTarget to reject '$bad'."
            Assert-True (-not [string]::IsNullOrWhiteSpace($err)) "Expected 4-arg error message for '$bad'."
            Assert-True (-not [TriV2.Engine]::ValidateGraduateTarget($bad, $alignDest, $alignSrc.FullName, [ref]$resolved, [ref]$err)) "Expected 5-arg ValidateGraduateTarget to reject '$bad'."
            Assert-True (-not [string]::IsNullOrWhiteSpace($err)) "Expected 5-arg error message for '$bad'."
            Assert-Throws { Move-TriProject -Name $alignSrc.Name -NewName $bad -Destination $alignDest -Path $alignRoot }
        }

        # Direct C# FileSystem guards reject Win32 device / extended-length prefixes before Path.GetFullPath
        $extInsideSrc = '\\?\' + (Join-Path $alignSrc.FullName 'child')
        Assert-Throws { [TriV2.Engine]::CopyDirectoryNoReparse($alignSrc.FullName, $extInsideSrc) } '*extended-length*'
        Assert-Throws { [TriV2.Engine]::MoveDirectorySafe($alignSrc.FullName, $extInsideSrc) } '*extended-length*'
        Assert-Throws { [TriV2.Engine]::MoveDirectorySafe($alignSrc.FullName, '\\.\C:\tri-dev-dst') } '*extended-length*'

        # Target same as source or inside source rejected by 5-arg ValidateGraduateTarget and Move-TriProject
        Assert-True (-not [TriV2.Engine]::ValidateGraduateTarget($alignSrc.FullName, $alignDest, $alignSrc.FullName, [ref]$resolved, [ref]$err)) 'Expected 5-arg rejection when target equals source.'
        Assert-True ($err -like '*same as the source*') "Unexpected same-as-source error: $err"

        $insideAbs = Join-Path $alignSrc.FullName 'child'
        Assert-True (-not [TriV2.Engine]::ValidateGraduateTarget($insideAbs, $alignDest, $alignSrc.FullName, [ref]$resolved, [ref]$err)) 'Expected 5-arg rejection when absolute target is inside source.'
        Assert-True ($err -like '*inside the source*') "Unexpected inside-source absolute error: $err"

        Assert-True (-not [TriV2.Engine]::ValidateGraduateTarget('child', $alignSrc.FullName, $alignSrc.FullName, [ref]$resolved, [ref]$err)) 'Expected 5-arg rejection when relative target resolves inside source.'
        Assert-True ($err -like '*inside the source*') "Unexpected inside-source relative error: $err"

        Assert-Throws { Move-TriProject -Name $alignSrc.Name -NewName $insideAbs -Destination $alignDest -Path $alignRoot } '*inside the source*'
        Assert-Throws { Move-TriProject -Name $alignSrc.Name -NewName 'child' -Destination $alignSrc.FullName -Path $alignRoot } '*inside the source*'

        # ValidateGraduateTarget expands ~/... cleanly to a normalized full path (4-arg & 5-arg)
        $uniqueLeaf = 'tri-tilde-test-' + [guid]::NewGuid().ToString('N')
        $tildeInput = "~/$uniqueLeaf/nested"
        $expectedExpanded = [IO.Path]::GetFullPath((Join-Path ([Environment]::GetFolderPath('UserProfile')) "$uniqueLeaf\nested")).TrimEnd('\')

        Assert-True ([TriV2.Engine]::ValidateGraduateTarget($tildeInput, $alignDest, [ref]$resolved, [ref]$err)) "Expected 4-arg ValidateGraduateTarget to accept '$tildeInput', got: $err"
        Assert-Equal $resolved $expectedExpanded
        Assert-True ([string]::IsNullOrEmpty($err)) "Expected empty 4-arg error for '$tildeInput', got: $err"

        Assert-True ([TriV2.Engine]::ValidateGraduateTarget($tildeInput, $alignDest, $alignSrc.FullName, [ref]$resolved, [ref]$err)) "Expected 5-arg ValidateGraduateTarget to accept '$tildeInput', got: $err"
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

    # --- v1.3.0 tests ---

    Check 'tri delete and tri rm safety confirmation (-Force required non-interactively)' {
        $delRoot = Join-Path $scratch 'delete-confirm-root'
        $pDel = New-TriProject '2026-07-01-keep-safe' -Path $delRoot
        $pRm = New-TriProject '2026-07-02-rm-safe' -Path $delRoot
        $markerDel = Join-Path $pDel.FullName 'keep.txt'
        $markerRm = Join-Path $pRm.FullName 'keep.txt'
        [IO.File]::WriteAllText($markerDel, 'preserve-me')
        [IO.File]::WriteAllText($markerRm, 'preserve-rm')

        $hostExe = (Get-Process -Id $PID).MainModule.FileName
        $resolvedManifest = [IO.Path]::GetFullPath($moduleManifest)
        $invokeRedirected = {
            param([string]$ScriptBody)
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = $hostExe
            $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($ScriptBody))
            $psi.Arguments = "-NoProfile -ExecutionPolicy Bypass -EncodedCommand $encoded"
            $psi.UseShellExecute = $false
            $psi.RedirectStandardInput = $true
            $psi.RedirectStandardOutput = $true
            $psi.RedirectStandardError = $true
            $psi.CreateNoWindow = $true
            $proc = [Diagnostics.Process]::Start($psi)
            try {
                $proc.StandardInput.Close()
                $stdoutTask = $proc.StandardOutput.ReadToEndAsync()
                $stderrTask = $proc.StandardError.ReadToEndAsync()
                if (-not $proc.WaitForExit(30000)) {
                    try { $proc.Kill() } catch {}
                    throw 'Child shell timed out.'
                }
                return [pscustomobject]@{
                    ExitCode = $proc.ExitCode
                    StdOut = $stdoutTask.Result
                    StdErr = $stderrTask.Result
                }
            } finally {
                $proc.Dispose()
            }
        }

        $mEsc = $resolvedManifest.Replace("'", "''")
        $rEsc = $delRoot.Replace("'", "''")

        # Without -Force in redirected/non-interactive mode: throws *Pass -Force* and preserves directory
        $resDelNoForce = & $invokeRedirected "`$ErrorActionPreference='Stop'; Import-Module '$mEsc' -Force; tri delete 'keep-safe' -Path '$rEsc'"
        Assert-True ($resDelNoForce.ExitCode -ne 0) 'Expected non-zero exit when tri delete runs without -Force non-interactively.'
        $combinedDelErr = $resDelNoForce.StdOut + "`n" + $resDelNoForce.StdErr
        Assert-True ($combinedDelErr -like '*Pass -Force*') "Unexpected tri delete error without -Force: $combinedDelErr"
        Assert-True (Test-Path -LiteralPath $pDel.FullName) 'Directory was deleted without -Force!'
        Assert-Equal ([IO.File]::ReadAllText($markerDel)) 'preserve-me'

        $resRmNoForce = & $invokeRedirected "`$ErrorActionPreference='Stop'; Import-Module '$mEsc' -Force; tri rm 'rm-safe' -Path '$rEsc'"
        Assert-True ($resRmNoForce.ExitCode -ne 0) 'Expected non-zero exit when tri rm runs without -Force non-interactively.'
        $combinedRmErr = $resRmNoForce.StdOut + "`n" + $resRmNoForce.StdErr
        Assert-True ($combinedRmErr -like '*Pass -Force*') "Unexpected tri rm error without -Force: $combinedRmErr"
        Assert-True (Test-Path -LiteralPath $pRm.FullName) 'Directory was deleted via tri rm without -Force!'
        Assert-Equal ([IO.File]::ReadAllText($markerRm)) 'preserve-rm'

        # Direct in-process -NonInteractive switch also refuses deletion without -Force
        Assert-Throws { tri rm 'rm-safe' -NonInteractive -Path $delRoot } '*Pass -Force*'
        Assert-True (Test-Path -LiteralPath $pRm.FullName) 'Directory was deleted via tri rm -NonInteractive without -Force!'

        # With -Force: deletes directory and prints "Deleted <path>"
        $resDelForce = & $invokeRedirected "`$ErrorActionPreference='Stop'; Import-Module '$mEsc' -Force; tri delete 'keep-safe' -Path '$rEsc' -Force"
        Assert-Equal $resDelForce.ExitCode 0
        Assert-True (-not (Test-Path -LiteralPath $pDel.FullName)) 'tri delete -Force did not remove directory.'
        Assert-True ($resDelForce.StdOut -like "*Deleted $($pDel.FullName)*") "Expected 'Deleted $($pDel.FullName)' in output, got: $($resDelForce.StdOut)"

        $resRmForce = & $invokeRedirected "`$ErrorActionPreference='Stop'; Import-Module '$mEsc' -Force; tri rm 'rm-safe' -Path '$rEsc' -Force"
        Assert-Equal $resRmForce.ExitCode 0
        Assert-True (-not (Test-Path -LiteralPath $pRm.FullName)) 'tri rm -Force did not remove directory.'
        Assert-True ($resRmForce.StdOut -like "*Deleted $($pRm.FullName)*") "Expected 'Deleted $($pRm.FullName)' in output, got: $($resRmForce.StdOut)"
    }

    Check 'unambiguous slug/fuzzy resolution and multi-word args across CLI verbs' {
        $slugRoot = Join-Path $scratch 'slug-verbs-root'
        $slugDest = Join-Path $scratch 'slug-verbs-dest'
        $pAlpha = New-TriProject '2026-02-01-alpha-poc' -Path $slugRoot
        $pDraft = New-TriProject '2026-02-02-old-draft' -Path $slugRoot
        $pSvcA = New-TriProject '2026-02-03-service-a' -Path $slugRoot
        $pSvcB = New-TriProject '2026-02-04-service-b' -Path $slugRoot

        # tri mv <slug> new multi word (without YYYY-MM-DD-)
        tri mv alpha-poc new multi word -Path $slugRoot
        $renamedPath = Join-Path $slugRoot '2026-02-01-new-multi-word'
        Assert-True (Test-Path -LiteralPath $renamedPath) 'tri mv with slug + multi-word new name failed.'
        Assert-True (-not (Test-Path -LiteralPath $pAlpha.FullName)) 'Original project remained after tri mv.'

        # tri grad <fuzzy-slug> promoted app (without YYYY-MM-DD-)
        tri grad nmw promoted app -Destination $slugDest -Path $slugRoot
        $gradPath = Join-Path $slugDest 'promoted-app'
        Assert-True (Test-Path -LiteralPath $gradPath) 'tri grad with fuzzy slug + multi-word target failed.'
        Assert-True (-not (Test-Path -LiteralPath $renamedPath)) 'Source project remained after tri grad.'
        Assert-Equal ([IO.Path]::GetFullPath((Get-Location).Path).TrimEnd('\')) ([IO.Path]::GetFullPath($gradPath).TrimEnd('\'))
        Set-Location -LiteralPath $originalLocation.Path

        # tri rm <slug> -Force (without YYYY-MM-DD-, including multi-word slug query)
        tri rm old draft -Force -Path $slugRoot
        Assert-True (-not (Test-Path -LiteralPath $pDraft.FullName)) 'tri rm with slug failed.'

        # Ambiguous slug throws *More than one* and mutates nothing
        Assert-Throws { tri mv service renamed-svc -Path $slugRoot } '*More than one*'
        Assert-Throws { tri grad service promoted-svc -Destination $slugDest -Path $slugRoot } '*More than one*'
        Assert-Throws { tri rm service -Force -Path $slugRoot } '*More than one*'
        Assert-True (Test-Path -LiteralPath $pSvcA.FullName) 'Ambiguous verb mutated service-a.'
        Assert-True (Test-Path -LiteralPath $pSvcB.FullName) 'Ambiguous verb mutated service-b.'
    }

    Check 'GitHub PR default naming derives <owner>-<repo>-pr-<id> without same-day collisions' {
        $prRoot = Join-Path $scratch 'pr-naming-root'
        $today = Get-Date -Format 'yyyy-MM-dd'
        $mod = Get-Module Tri

        # Offline unit test via Invoke-TriGit stub
        $origGit = & $mod { (Get-Command Invoke-TriGit -CommandType Function).ScriptBlock }
        $gitCalls = New-Object 'System.Collections.Generic.List[object]'
        try {
            & $mod {
                param($calls)
                $script:__TestPrGitCalls = $calls
                function script:Invoke-TriGit {
                    param([string[]]$Arguments)
                    $script:__TestPrGitCalls.Add($Arguments)
                    if ($Arguments.Count -ge 4 -and $Arguments[0] -eq 'clone') {
                        [void][IO.Directory]::CreateDirectory($Arguments[3])
                    }
                }
            } $gitCalls

            $pr42 = & $mod { param($r) New-TriClone -Repository 'https://github.com/octocat/hello-world/pull/42' -Name '' -Root $r } $prRoot
            $pr43 = & $mod { param($r) New-TriClone -Repository 'https://github.com/octocat/hello-world/pull/43/checks?tab=1#top' -Name '' -Root $r } $prRoot
            $pr44 = & $mod { param($r) New-TriClone -Repository 'https://github.com/octocat/hello-world.git/pull/44/changes/' -Name '' -Root $r } $prRoot
            Assert-Equal $pr42.Name "$today-octocat-hello-world-pr-42"
            Assert-Equal $pr43.Name "$today-octocat-hello-world-pr-43"
            Assert-Equal $pr44.Name "$today-octocat-hello-world-pr-44"
            Assert-True (Test-Path -LiteralPath $pr42.FullName) 'PR #42 dir missing.'
            Assert-True (Test-Path -LiteralPath $pr43.FullName) 'PR #43 dir missing.'
            Assert-True (Test-Path -LiteralPath $pr44.FullName) 'PR #44 dir missing.'
            Assert-Equal $gitCalls.Count 9
            Assert-ArrayEqual $gitCalls[4] @('-C', (Join-Path $prRoot "$today-octocat-hello-world-pr-43"), 'fetch', 'origin', 'refs/pull/43/head')
            Assert-ArrayEqual $gitCalls[7] @('-C', (Join-Path $prRoot "$today-octocat-hello-world-pr-44"), 'fetch', 'origin', 'refs/pull/44/head')
        } finally {
            & $mod {
                param($sb)
                Set-Item Function:\Invoke-TriGit -Value $sb
                Remove-Variable -Name __TestPrGitCalls -Scope Script -ErrorAction SilentlyContinue
            } $origGit
        }

        # End-to-end CLI collision probe (no network / no stub): verifies derived target path directly
        $preCreated = Join-Path $prRoot "$today-octocat-hello-world-pr-55"
        [void][IO.Directory]::CreateDirectory($preCreated)
        Assert-Throws { tri clone 'https://github.com/octocat/hello-world/pull/55/files' -Path $prRoot } "*Already exists*$today-octocat-hello-world-pr-55*"
    }

    Check 'PowerShell Tab completion (TabExpansion2) and Get-Help tri' {
        $tabRoot = Join-Path $scratch 'tab-complete-root'
        [void][IO.Directory]::CreateDirectory((Join-Path $tabRoot '2026-04-01-alpha-app'))
        [void][IO.Directory]::CreateDirectory((Join-Path $tabRoot '2026-04-02-space project'))
        [void][IO.Directory]::CreateDirectory((Join-Path $tabRoot "2026-04-03-o'brien app"))
        [void][IO.Directory]::CreateDirectory((Join-Path $tabRoot '.vscode'))
        [void][IO.Directory]::CreateDirectory((Join-Path $tabRoot '-dash-exp'))
        [void][IO.Directory]::CreateDirectory((Join-Path $tabRoot 'at@exp'))
        $env:TRI_PATH = $tabRoot

        # Subcommand completion
        $subComp = TabExpansion2 -inputScript 'tri gr' -cursorColumn 6
        $subTexts = @($subComp.CompletionMatches | ForEach-Object { $_.CompletionText })
        Assert-True ($subTexts -contains 'graduate') "Expected 'graduate' in completions, got: $($subTexts -join ', ')"
        Assert-True ($subTexts -contains 'grad') "Expected 'grad' in completions, got: $($subTexts -join ', ')"

        # Project name completion (plain, spaces quoted, apostrophe escaped)
        $alphaComp = TabExpansion2 -inputScript 'tri cd alpha' -cursorColumn 12
        $alphaTexts = @($alphaComp.CompletionMatches | ForEach-Object { $_.CompletionText })
        Assert-True ($alphaTexts -contains '2026-04-01-alpha-app') "Expected '2026-04-01-alpha-app', got: $($alphaTexts -join ', ')"

        $spaceComp = TabExpansion2 -inputScript 'tri cd space' -cursorColumn 12
        $spaceTexts = @($spaceComp.CompletionMatches | ForEach-Object { $_.CompletionText })
        Assert-True ($spaceTexts -contains "'2026-04-02-space project'") "Expected quoted space project completion, got: $($spaceTexts -join ', ')"

        $quoteScript = 'tri cd brien'
        $quoteComp = TabExpansion2 -inputScript $quoteScript -cursorColumn $quoteScript.Length
        $quoteTexts = @($quoteComp.CompletionMatches | ForEach-Object { $_.CompletionText })
        Assert-True ($quoteTexts -contains "'2026-04-03-o''brien app'") "Expected escaped-quote project completion, got: $($quoteTexts -join ', ')"

        # Arbitrary dot-prefixed directories excluded; leading '-' and '@' quoted
        $allComp = TabExpansion2 -inputScript 'tri cd ' -cursorColumn 7
        $allTexts = @($allComp.CompletionMatches | ForEach-Object { $_.CompletionText })
        Assert-True (-not ($allTexts -contains '.vscode')) "Dot-prefixed directory '.vscode' should not be suggested: $($allTexts -join ', ')"
        Assert-True ($allTexts -contains "'-dash-exp'") "Expected quoted leading-dash completion, got: $($allTexts -join ', ')"
        Assert-True ($allTexts -contains "'at@exp'") "Expected quoted '@' completion, got: $($allTexts -join ', ')"

        # -Path override respected during completion
        $env:TRI_PATH = Join-Path $scratch 'empty-tab-root'
        $overrideScript = "tri rm -Path '$($tabRoot.Replace("'", "''"))' alpha"
        $overrideComp = TabExpansion2 -inputScript $overrideScript -cursorColumn $overrideScript.Length
        $overrideTexts = @($overrideComp.CompletionMatches | ForEach-Object { $_.CompletionText })
        Assert-True ($overrideTexts -contains '2026-04-01-alpha-app') "Expected -Path override completion, got: $($overrideTexts -join ', ')"

        # Get-Help tri returns populated comment-based help
        $helpObj = Get-Help tri
        Assert-True ($null -ne $helpObj) 'Get-Help tri returned null.'
        Assert-True (-not [string]::IsNullOrWhiteSpace($helpObj.Synopsis)) 'Get-Help tri Synopsis is empty.'
        Assert-True ($helpObj.Synopsis -like '*experiment directories*') "Unexpected Get-Help tri Synopsis: $($helpObj.Synopsis)"
    }

    Check 'ProjectValidator direct unit tests (ResolveDatedName, ValidateRenameTarget, ExpandTilde)' {
        $pvRoot = Join-Path $scratch 'project-validator-root'
        $today = Get-Date -Format 'yyyy-MM-dd'
        [string]$outVal = $null
        [string]$outErr = $null

        # ResolveDatedName rejects 2026-01-01-CON consistently across C# and New-TriProject
        Assert-True (-not [TriV2.ProjectValidator]::ResolveDatedName('2026-01-01-CON', [ref]$outVal, [ref]$outErr)) 'Expected ResolveDatedName to reject 2026-01-01-CON.'
        Assert-True ($outErr -like '*reserved Windows device name*') "Unexpected ResolveDatedName error for 2026-01-01-CON: $outErr"
        Assert-True (-not [TriV2.ProjectValidator]::ResolveDatedName('2026-01-01-NUL.txt', [ref]$outVal, [ref]$outErr)) 'Expected ResolveDatedName to reject 2026-01-01-NUL.txt.'
        Assert-True (-not [TriV2.ProjectValidator]::ResolveDatedName('2026-01-01-', [ref]$outVal, [ref]$outErr)) 'Expected ResolveDatedName to reject bare date.'
        Assert-True (-not [TriV2.ProjectValidator]::ResolveDatedName('.tri.json', [ref]$outVal, [ref]$outErr)) 'Expected ResolveDatedName to reject .tri.json.'
        Assert-Throws { New-TriProject -Name '2026-01-01-CON' -Path $pvRoot } '*reserved Windows device name*'
        Assert-True ([TriV2.ProjectValidator]::ResolveDatedName('my cool exp', [ref]$outVal, [ref]$outErr)) "Expected ResolveDatedName to accept 'my cool exp', got: $outErr"
        Assert-Equal $outVal "$today-my-cool-exp"

        # ValidateRenameTarget: slug prefill date preservation, explicit date, case-only, identical, collision, bare date, reserved
        $it1 = New-Object TriV2.Item; $it1.Name = '2026-01-01-alpha'
        $it2 = New-Object TriV2.Item; $it2.Name = '2026-01-01-beta'
        $items = [TriV2.Item[]]@($it1, $it2)

        Assert-True ([TriV2.ProjectValidator]::ValidateRenameTarget('gamma ray', '2026-01-01-alpha', $items, [ref]$outVal, [ref]$outErr)) "Expected slug prefill rename to succeed, got: $outErr"
        Assert-Equal $outVal '2026-01-01-gamma-ray'

        Assert-True ([TriV2.ProjectValidator]::ValidateRenameTarget('2025-12-31-explicit', '2026-01-01-alpha', $items, [ref]$outVal, [ref]$outErr)) "Expected explicit date rename to succeed, got: $outErr"
        Assert-Equal $outVal '2025-12-31-explicit'

        Assert-True ([TriV2.ProjectValidator]::ValidateRenameTarget('Alpha', '2026-01-01-alpha', $items, [ref]$outVal, [ref]$outErr)) "Expected case-only rename to succeed, got: $outErr"
        Assert-Equal $outVal '2026-01-01-Alpha'

        Assert-True (-not [TriV2.ProjectValidator]::ValidateRenameTarget('alpha', '2026-01-01-alpha', $items, [ref]$outVal, [ref]$outErr)) 'Expected identical rename rejection.'
        Assert-True ($outErr -like '*must differ*') "Unexpected identical rename error: $outErr"

        Assert-True (-not [TriV2.ProjectValidator]::ValidateRenameTarget('BETA', '2026-01-01-alpha', $items, [ref]$outVal, [ref]$outErr)) 'Expected collision rename rejection.'
        Assert-True ($outErr -like '*already exists*') "Unexpected collision rename error: $outErr"

        Assert-True (-not [TriV2.ProjectValidator]::ValidateRenameTarget('2026-01-01-', '2026-01-01-alpha', $items, [ref]$outVal, [ref]$outErr)) 'Expected bare date rename rejection.'
        Assert-True ($outErr -like '*after the date prefix*') "Unexpected bare date rename error: $outErr"

        Assert-True (-not [TriV2.ProjectValidator]::ValidateRenameTarget('CON', '2026-01-01-alpha', $items, [ref]$outVal, [ref]$outErr)) 'Expected reserved device rename rejection.'
        Assert-True ($outErr -like '*reserved Windows device name*') "Unexpected reserved rename error: $outErr"

        # ExpandTilde with custom homeDir + 6-arg ValidateGraduateTarget
        $customHome = Join-Path $scratch 'custom-home'
        Assert-Equal ([TriV2.ProjectValidator]::ExpandTilde('~', $customHome)) $customHome
        Assert-Equal ([IO.Path]::GetFullPath([TriV2.ProjectValidator]::ExpandTilde('~/projects/app', $customHome))) ([IO.Path]::GetFullPath((Join-Path $customHome 'projects\app')))
        Assert-Equal ([IO.Path]::GetFullPath([TriV2.ProjectValidator]::ExpandTilde('~\projects\app', $customHome))) ([IO.Path]::GetFullPath((Join-Path $customHome 'projects\app')))
        Assert-Equal ([TriV2.ProjectValidator]::ExpandTilde('~other/foo', $customHome)) '~other/foo'
        Assert-Equal ([TriV2.ProjectValidator]::ExpandTilde('C:\abs\path', $customHome)) 'C:\abs\path'
        Assert-Equal ([TriV2.ProjectValidator]::ExpandTilde('~/C:/projects/foo', $customHome)) '~/C:/projects/foo'
        Assert-Equal ([TriV2.ProjectValidator]::ExpandTilde('~/', $customHome)) $customHome
        Assert-True (-not [TriV2.ProjectValidator]::ValidateGraduateTarget('~/C:/projects/foo', $pvRoot, $null, $customHome, [ref]$outVal, [ref]$outErr)) 'Expected rooted tilde suffix rejection.'

        $expectedGradHome = [IO.Path]::GetFullPath((Join-Path $customHome 'grad-out\my-app')).TrimEnd('\')
        Assert-True ([TriV2.ProjectValidator]::ValidateGraduateTarget('~/grad-out/my-app', $pvRoot, $null, $customHome, [ref]$outVal, [ref]$outErr)) "Expected 6-arg ValidateGraduateTarget with custom homeDir to succeed, got: $outErr"
        Assert-Equal $outVal $expectedGradHome
    }

    Check 'CopyDirectoryNoReparse direct unit tests (nested/read-only copy + junction rejection cleanup)' {
        $copyBase = Join-Path $scratch 'copy-no-reparse'
        $srcDir = Join-Path $copyBase 'src'
        $srcNested = Join-Path $srcDir 'sub\deep'
        [void][IO.Directory]::CreateDirectory($srcNested)
        $srcNormal = Join-Path $srcNested 'data.txt'
        $srcRo = Join-Path $srcDir 'sub\readonly.txt'
        [IO.File]::WriteAllText($srcNormal, 'deep-data')
        [IO.File]::WriteAllText($srcRo, 'ro-data')
        [IO.File]::SetAttributes($srcRo, ([IO.File]::GetAttributes($srcRo) -bor [IO.FileAttributes]::ReadOnly))

        $dstDir = Join-Path $copyBase 'dst-clean'
        [TriV2.Engine]::CopyDirectoryNoReparse($srcDir, $dstDir)
        Assert-True (Test-Path -LiteralPath $srcDir) 'CopyDirectoryNoReparse removed source directory.'
        Assert-Equal ([IO.File]::ReadAllText((Join-Path $dstDir 'sub\deep\data.txt'))) 'deep-data'
        $dstRo = Join-Path $dstDir 'sub\readonly.txt'
        Assert-Equal ([IO.File]::ReadAllText($dstRo)) 'ro-data'
        Assert-True ((([IO.File]::GetAttributes($dstRo)) -band [IO.FileAttributes]::ReadOnly) -ne 0) 'ReadOnly attribute was not preserved on copy.'

        # Reject nested directory junction AND clean up partial destination (including copied read-only file)
        $extTarget = Join-Path $copyBase 'ext-target'
        [void][IO.Directory]::CreateDirectory($extTarget)
        $extSecret = Join-Path $extTarget 'secret.txt'
        [IO.File]::WriteAllText($extSecret, 'untouched')

        $jSrc = Join-Path $copyBase 'src-with-junction'
        $jSub = Join-Path $jSrc 'a-copied-first'
        [void][IO.Directory]::CreateDirectory($jSub)
        $jRoFile = Join-Path $jSub 'partial-ro.txt'
        [IO.File]::WriteAllText($jRoFile, 'partial')
        [IO.File]::SetAttributes($jRoFile, ([IO.File]::GetAttributes($jRoFile) -bor [IO.FileAttributes]::ReadOnly))
        $jNestedLink = Join-Path $jSrc 'z-nested-link'
        & cmd /c mklink /J "$jNestedLink" "$extTarget" | Out-Null
        Assert-Equal $LASTEXITCODE 0

        $jDst = Join-Path $copyBase 'dst-should-be-cleaned'
        Assert-Throws { [TriV2.Engine]::CopyDirectoryNoReparse($jSrc, $jDst) } '*symbolic link or junction*'
        Assert-True (-not (Test-Path -LiteralPath $jDst)) 'Partial destination directory was not cleaned up after junction rejection!'
        Assert-True (Test-Path -LiteralPath $extTarget) 'External junction target was removed!'
        Assert-Equal ([IO.File]::ReadAllText($extSecret)) 'untouched'

        # Reject top-level junction without creating destination
        $topLink = Join-Path $copyBase 'top-link'
        & cmd /c mklink /J "$topLink" "$extTarget" | Out-Null
        Assert-Equal $LASTEXITCODE 0
        $topDst = Join-Path $copyBase 'dst-top-link'
        Assert-Throws { [TriV2.Engine]::CopyDirectoryNoReparse($topLink, $topDst) } '*symbolic link or junction*'
        Assert-True (-not (Test-Path -LiteralPath $topDst)) 'Destination directory was created for top-level junction.'
    }

    Check 'AnsiRenderer.RenderFrame headless TUI tests' {
        $esc = [string][char]27
        $emptyMatches = [TriV2.Match[]]@()
        $emptyBuf = New-Object TriV2.LineBuffer('')
        $noMarks = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)

        # 1. Empty-state guidance on 0 items (no query vs non-empty query)
        $emptyFrame = [TriV2.AnsiRenderer]::RenderFrame(
            100, 20, $emptyMatches, 0, 0, $emptyBuf, 'C:\tries', $null, $true,
            [TriV2.PickerMode]::Browse, $null, $null, $noMarks,
            $emptyBuf, $null, $emptyBuf, $null, 'C:\projects', $null
        )
        Assert-True ($emptyFrame.Contains('No experiments yet -- type a name to create YYYY-MM-DD-<name>')) 'Missing empty-root guidance text.'

        $emptyNoCreateFrame = [TriV2.AnsiRenderer]::RenderFrame(
            100, 20, $emptyMatches, 0, 0, $emptyBuf, 'C:\tries', $null, $false,
            [TriV2.PickerMode]::Browse, $null, $null, $noMarks,
            $emptyBuf, $null, $emptyBuf, $null, 'C:\projects', $null
        )
        Assert-True ($emptyNoCreateFrame.Contains('No experiments yet -- use tri new <name> to create one')) 'Missing empty-root guidance text when allowCreate is false.'

        $noMatchBuf = New-Object TriV2.LineBuffer('zzz')
        $noMatchFrame = [TriV2.AnsiRenderer]::RenderFrame(
            100, 20, $emptyMatches, 0, 0, $noMatchBuf, 'C:\tries', $null, $false,
            [TriV2.PickerMode]::Browse, $null, $null, $noMarks,
            $emptyBuf, $null, $emptyBuf, $null, 'C:\projects', $null
        )
        Assert-True ($noMatchFrame.Contains('No matching projects -- Ctrl-U to clear, or Esc to exit')) 'Missing no-match guidance text.'

        # 2. [wt] badge on IsWorktree = $true (both selected and unselected), absent on IsWorktree = $false
        $wtItem = New-Object TriV2.Item
        $wtItem.Name = '2026-05-01-wt-branch'
        $wtItem.LastUsed = [datetime]::UtcNow
        $wtItem.IsWorktree = $true
        $plainItem = New-Object TriV2.Item
        $plainItem.Name = '2026-05-02-plain-exp'
        $plainItem.LastUsed = [datetime]::UtcNow.AddHours(-2)
        $plainItem.IsWorktree = $false

        $pairMatches = [TriV2.Engine]::Rank([TriV2.Item[]]@($wtItem, $plainItem), '')
        $wtSelectedFrame = [TriV2.AnsiRenderer]::RenderFrame(
            100, 20, $pairMatches, 0, 0, $emptyBuf, 'C:\tries', $null, $true,
            [TriV2.PickerMode]::Browse, $null, $null, $noMarks,
            $emptyBuf, $null, $emptyBuf, $null, 'C:\projects', $null
        )
        Assert-True ($wtSelectedFrame.Contains("${esc}[0;7;90m[wt]")) 'Missing selected [wt] badge.'

        $wtUnselectedFrame = [TriV2.AnsiRenderer]::RenderFrame(
            100, 20, $pairMatches, 1, 0, $emptyBuf, 'C:\tries', $null, $true,
            [TriV2.PickerMode]::Browse, $null, $null, $noMarks,
            $emptyBuf, $null, $emptyBuf, $null, 'C:\projects', $null
        )
        Assert-True ($wtUnselectedFrame.Contains("${esc}[36m[wt]")) 'Missing unselected cyan [wt] badge.'

        $plainOnlyMatches = [TriV2.Engine]::Rank([TriV2.Item[]]@($plainItem), '')
        $plainFrame = [TriV2.AnsiRenderer]::RenderFrame(
            100, 20, $plainOnlyMatches, 0, 0, $emptyBuf, 'C:\tries', $null, $true,
            [TriV2.PickerMode]::Browse, $null, $null, $noMarks,
            $emptyBuf, $null, $emptyBuf, $null, 'C:\projects', $null
        )
        Assert-True (-not $plainFrame.Contains('[wt]')) 'Non-worktree project rendered unexpected [wt] badge.'

        # 3. Ctrl-R live -> YYYY-MM-DD- preview
        $renBuf = New-Object TriV2.LineBuffer('fresh slug')
        $renameFrame = [TriV2.AnsiRenderer]::RenderFrame(
            100, 20, $pairMatches, 0, 0, $emptyBuf, 'C:\tries', $null, $true,
            [TriV2.PickerMode]::Rename, '2026-05-01-wt-branch', $null, $noMarks,
            $renBuf, $null, $emptyBuf, $null, 'C:\projects', $null
        )
        Assert-True ($renameFrame.Contains('  ->  2026-05-01-fresh-slug')) 'Missing live Ctrl-R date-preserved preview.'

        $renExplicitBuf = New-Object TriV2.LineBuffer('2025-11-22-custom')
        $renameExplicitFrame = [TriV2.AnsiRenderer]::RenderFrame(
            100, 20, $pairMatches, 0, 0, $emptyBuf, 'C:\tries', $null, $true,
            [TriV2.PickerMode]::Rename, '2026-05-01-wt-branch', $null, $noMarks,
            $renExplicitBuf, $null, $emptyBuf, $null, 'C:\projects', $null
        )
        Assert-True ($renameExplicitFrame.Contains('  ->  2025-11-22-custom')) 'Missing live Ctrl-R explicit-date preview.'

        # 4. Semantic OK: (green 1;32m), ERR: (red 1;31m), WARN: (yellow 1;33m) status colors
        $okFrame = [TriV2.AnsiRenderer]::RenderFrame(
            100, 20, $pairMatches, 0, 0, $emptyBuf, 'C:\tries', $null, $true,
            [TriV2.PickerMode]::Browse, $null, $null, $noMarks,
            $emptyBuf, $null, $emptyBuf, $null, 'C:\projects', 'OK: Deleted 2026-05-01-wt-branch'
        )
        Assert-True ($okFrame.Contains("${esc}[1;32m  Deleted 2026-05-01-wt-branch${esc}[0m")) 'Missing green OK status styling.'
        Assert-True (-not $okFrame.Contains('OK:')) 'OK: prefix should be stripped in rendered status.'

        $errFrame = [TriV2.AnsiRenderer]::RenderFrame(
            100, 20, $pairMatches, 0, 0, $emptyBuf, 'C:\tries', $null, $true,
            [TriV2.PickerMode]::Browse, $null, $null, $noMarks,
            $emptyBuf, $null, $emptyBuf, $null, 'C:\projects', 'ERR: Delete failed: access denied'
        )
        Assert-True ($errFrame.Contains("${esc}[1;31m  Delete failed: access denied${esc}[0m")) 'Missing red ERR status styling.'
        Assert-True (-not $errFrame.Contains('ERR:')) 'ERR: prefix should be stripped in rendered status.'

        $warnFrame = [TriV2.AnsiRenderer]::RenderFrame(
            100, 20, $pairMatches, 0, 0, $emptyBuf, 'C:\tries', $null, $true,
            [TriV2.PickerMode]::Browse, $null, $null, $noMarks,
            $emptyBuf, $null, $emptyBuf, $null, 'C:\projects', 'WARN: Metadata warning'
        )
        Assert-True ($warnFrame.Contains("${esc}[1;33m  Metadata warning${esc}[0m")) 'Missing yellow WARN status styling.'
        Assert-True (-not $warnFrame.Contains('WARN:')) 'WARN: prefix should be stripped in rendered status.'

        # 5. (includes hidden marks) banner when a marked project is outside filtered matches
        $marks = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
        [void]$marks.Add('2026-05-01-wt-branch')
        [void]$marks.Add('2026-05-99-hidden-item')
        $hiddenMarkFrame = [TriV2.AnsiRenderer]::RenderFrame(
            120, 20, $pairMatches, 0, 0, $emptyBuf, 'C:\tries', $null, $true,
            [TriV2.PickerMode]::Browse, $null, $null, $marks,
            $emptyBuf, $null, $emptyBuf, $null, 'C:\projects', $null
        )
        Assert-True ($hiddenMarkFrame.Contains('2 marked for delete (includes hidden marks)')) 'Missing hidden-marks warning banner.'

        [void]$marks.Remove('2026-05-99-hidden-item')
        $visibleMarkFrame = [TriV2.AnsiRenderer]::RenderFrame(
            120, 20, $pairMatches, 0, 0, $emptyBuf, 'C:\tries', $null, $true,
            [TriV2.PickerMode]::Browse, $null, $null, $marks,
            $emptyBuf, $null, $emptyBuf, $null, 'C:\projects', $null
        )
        Assert-True ($visibleMarkFrame.Contains('1 marked for delete')) 'Missing visible mark count banner.'
        Assert-True (-not $visibleMarkFrame.Contains('(includes hidden marks)')) 'Unexpected hidden-marks banner when all marks are visible.'
    }

    Check 'LineBuffer.DeleteWordBackward separator segmentation (-, _, \, /)' {
        $buf = New-Object TriV2.LineBuffer('2026-12-01-api-gateway-poc')
        $buf.DeleteWordBackward(); Assert-Equal $buf.Text '2026-12-01-api-gateway-'
        $buf.DeleteWordBackward(); Assert-Equal $buf.Text '2026-12-01-api-'
        $buf.DeleteWordBackward(); Assert-Equal $buf.Text '2026-12-01-'
        $buf.DeleteWordBackward(); Assert-Equal $buf.Text '2026-12-'
        $buf.DeleteWordBackward(); Assert-Equal $buf.Text '2026-'
        $buf.DeleteWordBackward(); Assert-Equal $buf.Text ''

        $buf.SetText('D:\projects\my_app')
        $buf.DeleteWordBackward(); Assert-Equal $buf.Text 'D:\projects\my_'
        $buf.DeleteWordBackward(); Assert-Equal $buf.Text 'D:\projects\'
        $buf.DeleteWordBackward(); Assert-Equal $buf.Text 'D:\'
        $buf.DeleteWordBackward(); Assert-Equal $buf.Text ''

        $buf.SetText('~/src/my-repo/sub_dir')
        $buf.DeleteWordBackward(); Assert-Equal $buf.Text '~/src/my-repo/sub_'
        $buf.DeleteWordBackward(); Assert-Equal $buf.Text '~/src/my-repo/'
        $buf.DeleteWordBackward(); Assert-Equal $buf.Text '~/src/my-'
    }

    Check '2-process .tri.lock concurrency and FindStaleVisitKeys' {
        $concRoot = Join-Path $scratch 'lock-concurrency-root'
        $projA = New-TriProject '2026-06-01-proc-a' -Path $concRoot
        $projB = New-TriProject '2026-06-02-proc-b' -Path $concRoot

        $hostExe = (Get-Process -Id $PID).MainModule.FileName
        $resolvedManifest = [IO.Path]::GetFullPath($moduleManifest)
        $mEsc = $resolvedManifest.Replace("'", "''")
        $rEsc = $concRoot.Replace("'", "''")

        $startWorker = {
            param([string]$ProjName)
            $pEsc = $ProjName.Replace("'", "''")
            $scriptText = "`$ErrorActionPreference='Stop'; `$ProgressPreference='SilentlyContinue'; Import-Module '$mEsc' -Force; for (`$i=0; `$i -lt 5; `$i++) { Enter-TriProject '$pEsc' -Path '$rEsc' }"
            $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($scriptText))
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = $hostExe
            $psi.Arguments = "-NoProfile -ExecutionPolicy Bypass -EncodedCommand $encoded"
            $psi.UseShellExecute = $false
            $psi.RedirectStandardOutput = $true
            $psi.RedirectStandardError = $true
            $psi.CreateNoWindow = $true
            return [Diagnostics.Process]::Start($psi)
        }

        $proc1 = & $startWorker $projA.Name
        $proc2 = & $startWorker $projB.Name
        try {
            $out1 = $proc1.StandardOutput.ReadToEndAsync()
            $err1 = $proc1.StandardError.ReadToEndAsync()
            $out2 = $proc2.StandardOutput.ReadToEndAsync()
            $err2 = $proc2.StandardError.ReadToEndAsync()
            $done1 = $proc1.WaitForExit(30000)
            $done2 = $proc2.WaitForExit(30000)
            Assert-True ($done1 -and $done2) 'Concurrent child shells timed out.'
            Assert-Equal $proc1.ExitCode 0
            Assert-Equal $proc2.ExitCode 0
            Assert-True ([string]::IsNullOrWhiteSpace($err1.Result)) "Worker 1 stderr: $($err1.Result)"
            Assert-True ([string]::IsNullOrWhiteSpace($err2.Result)) "Worker 2 stderr: $($err2.Result)"
        } finally {
            if ($proc1) { try { if (-not $proc1.HasExited) { $proc1.Kill() } } catch {}; $proc1.Dispose() }
            if ($proc2) { try { if (-not $proc2.HasExited) { $proc2.Kill() } } catch {}; $proc2.Dispose() }
        }

        $statePath = Join-Path $concRoot '.tri.json'
        Assert-True (Test-Path -LiteralPath $statePath) '.tri.json missing after concurrent visits.'
        $state = [IO.File]::ReadAllText($statePath, [Text.Encoding]::UTF8) | ConvertFrom-Json
        Assert-Equal $state.Version 1
        $keys = @($state.Visits.PSObject.Properties | ForEach-Object { $_.Name })
        Assert-True ($keys -contains $projA.Name) "Concurrent visit for $($projA.Name) was lost!"
        Assert-True ($keys -contains $projB.Name) "Concurrent visit for $($projB.Name) was lost!"
        $leftoverTmp = @(Get-ChildItem -LiteralPath $concRoot -Force -Filter '.tri.*.tmp' -ErrorAction SilentlyContinue)
        Assert-Equal $leftoverTmp.Count 0

        # Direct unit tests for FindStaleVisitKeys
        $stale1 = @([TriV2.Engine]::FindStaleVisitKeys($concRoot, [string[]]@($projA.Name, $projB.Name, '2026-06-03-deleted', '2026-06-04-keep'), '2026-06-04-keep'))
        Assert-ArrayEqual $stale1 @('2026-06-03-deleted')

        Remove-Item -LiteralPath $projB.FullName -Recurse -Force
        $stale2 = @([TriV2.Engine]::FindStaleVisitKeys($concRoot, [string[]]@($projA.Name, $projB.Name), $null))
        Assert-ArrayEqual $stale2 @($projB.Name)
    }

    Check 'C# TriV2.Engine.Rank vs docs/ranker.js golden-vector parity (1e-12, tie-break & CreateName)' {
        $nodeCmd = Get-Command node -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
        if (-not $nodeCmd) {
            Write-Host '  (skipped: node not found in PATH)' -ForegroundColor Yellow
            return
        }
        $rankerJs = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\docs\ranker.js'))
        Assert-True ([IO.File]::Exists($rankerJs)) "Missing docs/ranker.js at $rankerJs"

        $epoch = New-Object datetime(1970, 1, 1, 0, 0, 0, [DateTimeKind]::Utc)
        $nowMs = [long][math]::Floor(([datetime]::UtcNow - $epoch).TotalMilliseconds)
        $nowUtc = $epoch.AddMilliseconds($nowMs)

        $specs = @(
            @{ Name = '2026-01-01-api'; HoursAgo = 24 },
            @{ Name = '2026-01-02-application'; HoursAgo = 1 },
            @{ Name = '2026-01-03-a-very-long-experiment-api'; HoursAgo = 12 },
            @{ Name = '2026-01-04-x-very-long-experiment-api'; HoursAgo = 12 },
            @{ Name = '2026-01-05-redis-experiment'; HoursAgo = 6 },
            @{ Name = '2026-01-06-foo  bar'; HoursAgo = 3 },
            @{ Name = '2026-01-07-api-gateway'; HoursAgo = 48 },
            @{ Name = '2026-01-08-中文-api-实验'; HoursAgo = 2 },
            @{ Name = '2026-01-09-中文测试'; HoursAgo = 10 },
            @{ Name = '2026-01-01-a_b'; HoursAgo = 5 },
            @{ Name = '2026-01-01-aa'; HoursAgo = 5 },
            @{ Name = 'api'; HoursAgo = 72 }
        )
        $queries = @('', 'a', 'ap', 'api', 'rds', 'foo bar', '中文', '中文 api')

        $csItems = New-Object 'System.Collections.Generic.List[TriV2.Item]'
        $jsItems = New-Object 'System.Collections.Generic.List[object]'
        foreach ($spec in $specs) {
            $ts = $nowUtc.AddHours(-$spec.HoursAgo)
            $it = New-Object TriV2.Item
            $it.Name = $spec.Name
            $it.LastUsed = $ts
            $csItems.Add($it)
            $jsItems.Add(@{
                name = $spec.Name
                lastUsedMs = [long][math]::Round(($ts - $epoch).TotalMilliseconds)
            })
        }
        $csArray = $csItems.ToArray()

        $csByQuery = @{}
        foreach ($q in $queries) {
            $csByQuery[$q] = @([TriV2.Engine]::Rank($csArray, $q, $nowUtc))
        }

        # CreateName parity setup
        $todayPrefix = (Get-Date -Format 'yyyy-MM-dd') + '-'
        $existingTodayName = "${todayPrefix}existing-today"
        $createExistingCs = New-Object TriV2.Item
        $createExistingCs.Name = $existingTodayName
        $createExistingCs.LastUsed = $nowUtc
        $createOlderCs = New-Object TriV2.Item
        $createOlderCs.Name = '2025-01-01-fresh'
        $createOlderCs.LastUsed = $nowUtc
        $createCsItems = [TriV2.Item[]]@($createExistingCs, $createOlderCs)
        $createJsItems = @(
            @{ name = $existingTodayName },
            @{ name = '2025-01-01-fresh' }
        )
        $createQueries = @('fresh', 'CON', '2026-01-01-CON', '2026-01-01-', '.tri.json', 'existing-today', 'foo bar', '2025-05-05-custom')
        $csCreateResults = @()
        foreach ($cq in $createQueries) {
            $csCreateResults += [TriV2.ProjectValidator]::CreateName($cq, $createCsItems, $true)
        }

        $parityDir = Join-Path $scratch 'ranker-parity'
        [void][IO.Directory]::CreateDirectory($parityDir)
        $inJson = Join-Path $parityDir 'input.json'
        $outJson = Join-Path $parityDir 'output.json'
        $runnerJs = Join-Path $parityDir 'run-parity.js'
        $utf8NoBom = New-Object Text.UTF8Encoding($false)

        $payload = @{
            rankerPath = $rankerJs
            nowMs = $nowMs
            items = $jsItems.ToArray()
            queries = $queries
            todayPrefix = $todayPrefix
            createItems = $createJsItems
            createQueries = $createQueries
        } | ConvertTo-Json -Depth 6
        [IO.File]::WriteAllText($inJson, $payload, $utf8NoBom)

        $jsDriver = @'
const fs = require('fs');
const input = JSON.parse(fs.readFileSync(process.argv[2], 'utf8'));
const ranker = require(input.rankerPath);
const cases = input.queries.map(q => ({
  query: q,
  results: ranker.rankItems(input.items, q, input.nowMs).map(r => ({
    name: r.item.name,
    score: r.score,
    matchedIndices: r.matchedIndices
  }))
}));
const createCases = input.createQueries.map(q => ({
  query: q,
  result: ranker.computeCreateName(q, input.createItems, input.todayPrefix)
}));
fs.writeFileSync(process.argv[3], JSON.stringify({ cases: cases, createCases: createCases }), 'utf8');
'@
        [IO.File]::WriteAllText($runnerJs, $jsDriver, $utf8NoBom)

        & $nodeCmd.Source $runnerJs $inJson $outJson
        Assert-Equal $LASTEXITCODE 0
        $parsedOut = [IO.File]::ReadAllText($outJson, [Text.Encoding]::UTF8) | ConvertFrom-Json
        $jsOut = @($parsedOut.cases)
        Assert-Equal $jsOut.Count $queries.Count

        for ($qi = 0; $qi -lt $queries.Count; $qi++) {
            $q = $queries[$qi]
            Assert-Equal $jsOut[$qi].query $q
            $csRes = @($csByQuery[$q])
            $jsRes = @($jsOut[$qi].results)
            Assert-Equal $csRes.Count $jsRes.Count
            for ($i = 0; $i -lt $csRes.Count; $i++) {
                Assert-Equal $csRes[$i].Item.Name $jsRes[$i].name
                $csIdx = @($csRes[$i].MatchedIndices)
                $jsIdx = @($jsRes[$i].matchedIndices)
                Assert-ArrayEqual $csIdx $jsIdx
                $diff = [math]::Abs($csRes[$i].Score - [double]$jsRes[$i].score)
                Assert-True ($diff -lt 1e-12) "Score parity drift for query '$q' item '$($csRes[$i].Item.Name)': C#=$($csRes[$i].Score) JS=$($jsRes[$i].score) diff=$diff"
            }
        }

        # Tied-score / tied-timestamp OrdinalIgnoreCase order: '2026-01-01-aa' before '2026-01-01-a_b'
        $csNamesEmpty = @($csByQuery[''] | ForEach-Object { $_.Item.Name })
        $jsNamesEmpty = @($jsOut[0].results | ForEach-Object { $_.name })
        Assert-True ([Array]::IndexOf($csNamesEmpty, '2026-01-01-aa') -lt [Array]::IndexOf($csNamesEmpty, '2026-01-01-a_b')) 'C# tie-break should place 2026-01-01-aa before 2026-01-01-a_b.'
        Assert-True ([Array]::IndexOf($jsNamesEmpty, '2026-01-01-aa') -lt [Array]::IndexOf($jsNamesEmpty, '2026-01-01-a_b')) 'JS tie-break should place 2026-01-01-aa before 2026-01-01-a_b.'

        # Mixed DateTimeKind (Local vs Utc) tie-break in C# Rank (both future timestamps clamp recency to 4.0)
        $itemEarlierUtc = New-Object TriV2.Item; $itemEarlierUtc.Name = 'a-earlier-utc'; $itemEarlierUtc.LastUsed = $nowUtc.AddMinutes(10)
        $itemLaterLocal = New-Object TriV2.Item; $itemLaterLocal.Name = 'z-later-local'; $itemLaterLocal.LastUsed = $nowUtc.AddMinutes(20).ToLocalTime()
        $mixed1 = @([TriV2.Engine]::Rank([TriV2.Item[]]@($itemEarlierUtc, $itemLaterLocal), '', $nowUtc))
        Assert-Equal $mixed1[0].Item.Name 'z-later-local'
        Assert-Equal $mixed1[1].Item.Name 'a-earlier-utc'

        $itemEarlierLocal = New-Object TriV2.Item; $itemEarlierLocal.Name = 'a-earlier-local'; $itemEarlierLocal.LastUsed = $nowUtc.AddMinutes(10).ToLocalTime()
        $itemLaterUtc = New-Object TriV2.Item; $itemLaterUtc.Name = 'z-later-utc'; $itemLaterUtc.LastUsed = $nowUtc.AddMinutes(20)
        $mixed2 = @([TriV2.Engine]::Rank([TriV2.Item[]]@($itemEarlierLocal, $itemLaterUtc), '', $nowUtc))
        Assert-Equal $mixed2[0].Item.Name 'z-later-utc'
        Assert-Equal $mixed2[1].Item.Name 'a-earlier-local'

        # CreateName vs computeCreateName parity across 8 cases
        $jsCreateOut = @($parsedOut.createCases)
        Assert-Equal $jsCreateOut.Count $createQueries.Count
        $expectedCreate = @(
            "${todayPrefix}fresh",
            $null,
            $null,
            $null,
            $null,
            $null,
            "${todayPrefix}foo-bar",
            '2025-05-05-custom'
        )
        for ($ci = 0; $ci -lt $createQueries.Count; $ci++) {
            $cq = $createQueries[$ci]
            $csVal = $csCreateResults[$ci]
            $jsVal = $jsCreateOut[$ci].result
            $expVal = $expectedCreate[$ci]
            Assert-Equal $jsCreateOut[$ci].query $cq
            Assert-True (($null -eq $csVal) -eq ($null -eq $jsVal)) "CreateName null parity mismatch for '$cq': C#=<$csVal> JS=<$jsVal>"
            Assert-Equal $csVal $jsVal
            Assert-Equal $csVal $expVal
        }
    }

    # --- v1.3.1 tests ---

    Check 'double-space slug resolution, ambiguous candidate listing, and empty NonInteractive refusal' {
        $dsRoot = Join-Path $scratch 'double-space-root'
        $pDouble = Join-Path $dsRoot '2026-01-01-foo  bar'
        $pSecond = Join-Path $dsRoot '2026-01-01-foo-bar-2'
        [void][IO.Directory]::CreateDirectory($pDouble)
        [void][IO.Directory]::CreateDirectory($pSecond)

        # tri cd 'foo bar' -NonInteractive enters '2026-01-01-foo  bar'
        tri cd 'foo bar' -NonInteractive -Path $dsRoot
        Assert-Equal (Split-Path -Leaf (Get-Location).Path) '2026-01-01-foo  bar'
        Set-Location -LiteralPath $originalLocation.Path
        [Environment]::CurrentDirectory = $originalProcessDir

        # tri rm 'foo' -Force throws listing BOTH candidates
        $ambigErr = $null
        try { tri rm 'foo' -Force -Path $dsRoot | Out-Null } catch { $ambigErr = $_.Exception.Message }
        Assert-True ($null -ne $ambigErr) 'Expected ambiguous tri rm to throw.'
        Assert-True ($ambigErr -like '*More than one*') "Unexpected ambiguity message: $ambigErr"
        Assert-True ($ambigErr -like '*2026-01-01-foo  bar*') "Ambiguity error missing '2026-01-01-foo  bar': $ambigErr"
        Assert-True ($ambigErr -like '*2026-01-01-foo-bar-2*') "Ambiguity error missing '2026-01-01-foo-bar-2': $ambigErr"
        Assert-True (Test-Path -LiteralPath $pDouble) 'Ambiguous tri rm deleted first project!'
        Assert-True (Test-Path -LiteralPath $pSecond) 'Ambiguous tri rm deleted second project!'

        # tri rm 'foo bar' -Force uniquely deletes '2026-01-01-foo  bar'
        tri rm 'foo bar' -Force -Path $dsRoot
        Assert-True (-not (Test-Path -LiteralPath $pDouble)) 'Unique double-space tri rm did not delete target.'
        Assert-True (Test-Path -LiteralPath $pSecond) 'Unique double-space tri rm wrongly deleted sibling.'

        # With only 1 project remaining, tri cd -NonInteractive (empty query) throws instead of silently entering it
        $cwdBefore = (Get-Location).Path
        Assert-Throws { tri cd -NonInteractive -Path $dsRoot } '*No matching project*'
        Assert-Equal (Get-Location).Path $cwdBefore
    }

    Check 'subcommand -h / --help interception and -- escape' {
        $helpRoot = Join-Path $scratch 'subcmd-help-root'
        $keptProj = New-TriProject '2026-08-01-keep-safe' -Path $helpRoot
        $today = Get-Date -Format 'yyyy-MM-dd'

        $newHelpOut = (tri new --help -Path $helpRoot | Out-String)
        Assert-True ($newHelpOut -match 'tri new') "Expected help text from 'tri new --help', got: $newHelpOut"
        Assert-Equal @(Get-ChildItem -LiteralPath $helpRoot -Directory).Count 1

        $rmHelpOut = (tri rm -h -Path $helpRoot | Out-String)
        Assert-True ($rmHelpOut -match 'tri delete') "Expected help text from 'tri rm -h', got: $rmHelpOut"
        Assert-True (Test-Path -LiteralPath $keptProj.FullName) 'tri rm -h deleted existing project!'

        $rmTailHelpOut = (tri rm $keptProj.Name --help -Path $helpRoot | Out-String)
        Assert-True ($rmTailHelpOut -match 'tri delete') "Expected help text from 'tri rm <name> --help', got: $rmTailHelpOut"
        Assert-True (Test-Path -LiteralPath $keptProj.FullName) 'tri rm <name> --help deleted existing project!'

        # Escaped with -- creates YYYY-MM-DD---help and enters it cleanly
        $env:TRI_PATH = $helpRoot
        tri new -- --help
        Assert-Equal (Split-Path -Leaf (Get-Location).Path) "$today---help"
        Assert-Equal ([IO.Path]::GetFullPath((Split-Path -Parent (Get-Location).Path)).TrimEnd('\')) ([IO.Path]::GetFullPath($helpRoot).TrimEnd('\'))

        # Quoted '--' also works with trailing -Path
        tri new '--' -h -Path $helpRoot
        Assert-Equal (Split-Path -Leaf (Get-Location).Path) "$today--h"
        Assert-Equal ([IO.Path]::GetFullPath((Split-Path -Parent (Get-Location).Path)).TrimEnd('\')) ([IO.Path]::GetFullPath($helpRoot).TrimEnd('\'))
    }

    Check 'Git PR failure cleanup, tilde expansion in worktree/shorthand, and graduate/migrate CWD sync' {
        $prFailRoot = Join-Path $scratch 'pr-fail-cleanup-root'
        $today = Get-Date -Format 'yyyy-MM-dd'

        # Create a real local bare Git repo so clone succeeds and PR fetch genuinely fails offline
        $seedRepo = Join-Path $scratch 'pr-seed-repo'
        $bareRepo = Join-Path $scratch 'pr-bare-repo.git'
        [void][IO.Directory]::CreateDirectory($seedRepo)
        & git init --quiet $seedRepo
        [IO.File]::WriteAllText((Join-Path $seedRepo 'README.md'), 'seed')
        & git -C $seedRepo add -- README.md
        & git -C $seedRepo -c user.name=TriTests -c user.email=tri@example.invalid -c commit.gpgSign=false commit --quiet -m initial
        if ($LASTEXITCODE -ne 0) { throw 'Cannot create seed Git repo for PR failure cleanup test.' }
        & git clone --bare --quiet $seedRepo $bareRepo
        if ($LASTEXITCODE -ne 0) { throw 'Cannot create bare Git repo for PR failure cleanup test.' }

        $mod = Get-Module Tri
        $origGit = & $mod { (Get-Command Invoke-TriGit -CommandType Function).ScriptBlock }
        try {
            & $mod {
                param($origSb, $localBare)
                $script:__TestOrigGit = $origSb
                $script:__TestLocalBare = $localBare
                function script:Invoke-TriGit {
                    param([string[]]$Arguments)
                    if ($Arguments.Count -ge 4 -and $Arguments[0] -eq 'clone' -and $Arguments[2] -eq 'https://github.com/octocat/hello-world.git') {
                        & $script:__TestOrigGit -Arguments @('clone', '--', $script:__TestLocalBare, $Arguments[3])
                        return
                    }
                    & $script:__TestOrigGit -Arguments $Arguments
                }
            } $origGit $bareRepo

            $expectedOrphan = Join-Path $prFailRoot "$today-octocat-hello-world-pr-99999"
            Assert-Throws { tri clone 'https://github.com/octocat/hello-world/pull/99999' -Path $prFailRoot } '*Git failed*'
            Assert-True (-not (Test-Path -LiteralPath $expectedOrphan)) "Orphan PR directory was left behind after failed fetch: $expectedOrphan"
        } finally {
            & $mod {
                param($sb)
                Set-Item Function:\Invoke-TriGit -Value $sb
                Remove-Variable -Name __TestOrigGit -Scope Script -ErrorAction SilentlyContinue
                Remove-Variable -Name __TestLocalBare -Scope Script -ErrorAction SilentlyContinue
            } $origGit
        }

        # Tilde (~) expansion in worktree and shorthand routing (without mutating $HOME)
        $fakeLeaf = 'tri-nonexistent-wt-' + [guid]::NewGuid().ToString('N')
        $expectedExpandedHome = Join-Path $HOME $fakeLeaf
        Assert-Throws { tri worktree "~/$fakeLeaf" -Path $prFailRoot } "*$expectedExpandedHome*"
        Assert-Throws { tri "~/$fakeLeaf" -Path $prFailRoot } "*$expectedExpandedHome*"

        # tri graduate and tri migrate keep [Environment]::CurrentDirectory synced with FileSystem ProviderPath
        $syncRoot = Join-Path $scratch 'cwd-sync-root'
        $syncGradDest = Join-Path $scratch 'cwd-sync-grad-dest'
        $syncProj = New-TriProject '2026-09-01-sync-grad' -Path $syncRoot
        Set-Location -LiteralPath $originalLocation.Path
        [Environment]::CurrentDirectory = $originalProcessDir

        tri graduate $syncProj.Name -Destination $syncGradDest -Path $syncRoot
        $expectedGradSync = [IO.Path]::GetFullPath((Join-Path $syncGradDest 'sync-grad')).TrimEnd('\')
        $psGradPath = [IO.Path]::GetFullPath((Get-Location -PSProvider FileSystem).ProviderPath).TrimEnd('\')
        $procGradPath = [IO.Path]::GetFullPath([Environment]::CurrentDirectory).TrimEnd('\')
        Assert-Equal $psGradPath $expectedGradSync
        Assert-Equal $procGradPath $psGradPath

        Set-Location -LiteralPath $originalLocation.Path
        [Environment]::CurrentDirectory = $originalProcessDir

        $syncMigSrc = Join-Path $scratch '2024-09-02-sync-mig'
        [void][IO.Directory]::CreateDirectory($syncMigSrc)
        tri migrate $syncMigSrc -Path $syncRoot
        $expectedMigSync = [IO.Path]::GetFullPath((Join-Path $syncRoot '2024-09-02-sync-mig')).TrimEnd('\')
        $psMigPath = [IO.Path]::GetFullPath((Get-Location -PSProvider FileSystem).ProviderPath).TrimEnd('\')
        $procMigPath = [IO.Path]::GetFullPath([Environment]::CurrentDirectory).TrimEnd('\')
        Assert-Equal $psMigPath $expectedMigSync
        Assert-Equal $procMigPath $psMigPath
    }

    Check 'upgraded Tab completion (mid-line, filesystem fallback, recency, backtick) and exported cmdlet Get-Help' {
        $tabRoot = Join-Path $scratch 'tab-v131-root'
        [void][IO.Directory]::CreateDirectory((Join-Path $tabRoot '2026-04-01-alpha-app'))
        [void][IO.Directory]::CreateDirectory((Join-Path $tabRoot '2025-01-01-older-recent'))
        [void][IO.Directory]::CreateDirectory((Join-Path $tabRoot '2026-04-05-newer-stale'))
        [void][IO.Directory]::CreateDirectory((Join-Path $tabRoot 'tick`exp'))
        $env:TRI_PATH = $tabRoot

        # Mid-line cursor completion
        $midComp = TabExpansion2 -inputScript 'tri mv alpha newname' -cursorColumn 12
        $midTexts = @($midComp.CompletionMatches | ForEach-Object { $_.CompletionText })
        Assert-True ($midTexts -contains '2026-04-01-alpha-app') "Expected mid-line completion '2026-04-01-alpha-app', got: $($midTexts -join ', ')"

        # Filesystem fallback for migrate, worktree, and grad 2nd arg
        $fsTargetDir = Join-Path $scratch 'tab-fs-target-dir'
        [void][IO.Directory]::CreateDirectory($fsTargetDir)
        Set-Location -LiteralPath $scratch
        foreach ($fsScript in @('tri migrate .\tab-fs-t', 'tri worktree .\tab-fs-t', 'tri grad alpha .\tab-fs-t')) {
            $fsComp = TabExpansion2 -inputScript $fsScript -cursorColumn $fsScript.Length
            $fsTexts = @($fsComp.CompletionMatches | ForEach-Object { $_.CompletionText })
            Assert-True (@($fsTexts | Where-Object { $_ -like '*tab-fs-target-dir*' }).Count -ge 1) "Expected filesystem completion for '$fsScript', got: $($fsTexts -join ', ')"
        }
        Set-Location -LiteralPath $originalLocation.Path

        # Recency ordering from .tri.json puts recently visited older-dated project FIRST
        $visitsJson = @{
            Version = 1
            Visits = @{
                '2025-01-01-older-recent' = '2026-12-01T12:00:00.0000000Z'
                '2026-04-05-newer-stale'  = '2026-01-01T12:00:00.0000000Z'
            }
        } | ConvertTo-Json -Depth 4
        [IO.File]::WriteAllText((Join-Path $tabRoot '.tri.json'), $visitsJson, (New-Object Text.UTF8Encoding($false)))

        $recComp = TabExpansion2 -inputScript 'tri cd ' -cursorColumn 7
        $recTexts = @($recComp.CompletionMatches | ForEach-Object { $_.CompletionText })
        Assert-True ($recTexts.Count -ge 4) "Expected at least 4 completions, got: $($recTexts -join ', ')"
        Assert-Equal $recTexts[0] '2025-01-01-older-recent'

        # Backtick-containing directory name is single-quoted
        Assert-True ($recTexts -contains "'tick``exp'") "Expected single-quoted backtick completion, got: $($recTexts -join ', ')"

        # All 7 exported cmdlets return non-empty Synopsis
        $exportedCmds = @('Get-TriProject', 'New-TriProject', 'Enter-TriProject', 'Remove-TriProject', 'Rename-TriProject', 'Move-TriProject', 'Import-TriProject')
        foreach ($cmdName in $exportedCmds) {
            $h = Get-Help $cmdName
            Assert-True ($null -ne $h) "Get-Help $cmdName returned null."
            Assert-True (-not [string]::IsNullOrWhiteSpace($h.Synopsis)) "Get-Help $cmdName Synopsis is empty."
        }
    }

    Check 'C# v1.3.1 engine checks (AnsiRenderer, LineBuffer word nav, CopyDirectory attrs/timestamps, LoadItems, Pick10)' {
        $esc = [string][char]27
        $emptyMatches = [TriV2.Match[]]@()
        $emptyBuf = New-Object TriV2.LineBuffer('')
        $noMarks = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)

        $sampleItem = New-Object TriV2.Item
        $sampleItem.Name = '2026-05-01-sample'
        $sampleItem.LastUsed = [datetime]::UtcNow
        $sampleMatches = [TriV2.Engine]::Rank([TriV2.Item[]]@($sampleItem), '')

        # [cd] header when allowCreate=$false
        $cdHeaderFrame = [TriV2.AnsiRenderer]::RenderFrame(
            100, 20, $sampleMatches, 0, 0, $emptyBuf, 'C:\tries', $null, $false,
            [TriV2.PickerMode]::Browse, $null, $null, $noMarks,
            $emptyBuf, $null, $emptyBuf, $null, 'C:\projects', $null
        )
        Assert-True ($cdHeaderFrame.Contains('[cd]')) 'Expected [cd] header badge when allowCreate is false.'

        $createHeaderFrame = [TriV2.AnsiRenderer]::RenderFrame(
            100, 20, $sampleMatches, 0, 0, $emptyBuf, 'C:\tries', $null, $true,
            [TriV2.PickerMode]::Browse, $null, $null, $noMarks,
            $emptyBuf, $null, $emptyBuf, $null, 'C:\projects', $null
        )
        Assert-True (-not $createHeaderFrame.Contains('[cd]')) 'Unexpected [cd] header badge when allowCreate is true.'

        # Cannot create: *reserved Windows device name* when query is CON and allowCreate=$true
        $conBuf = New-Object TriV2.LineBuffer('CON')
        $conFrame = [TriV2.AnsiRenderer]::RenderFrame(
            100, 20, $emptyMatches, 0, 0, $conBuf, 'C:\tries', $null, $true,
            [TriV2.PickerMode]::Browse, $null, $null, $noMarks,
            $emptyBuf, $null, $emptyBuf, $null, 'C:\projects', $null
        )
        Assert-True ($conFrame -like '*Cannot create:*reserved Windows device name*') "Expected reserved device create guidance, got: $conFrame"

        # Compact legend on width=80 (^R rename) vs full legend on width=100 (Ctrl-R rename)
        $compactFrame = [TriV2.AnsiRenderer]::RenderFrame(
            80, 20, $sampleMatches, 0, 0, $emptyBuf, 'C:\tries', $null, $true,
            [TriV2.PickerMode]::Browse, $null, $null, $noMarks,
            $emptyBuf, $null, $emptyBuf, $null, 'C:\projects', $null
        )
        Assert-True ($compactFrame.Contains('^R rename')) 'Expected compact legend (^R rename) at width=80.'
        Assert-True (-not $compactFrame.Contains('Ctrl-R rename')) 'Unexpected full legend (Ctrl-R rename) at width=80.'
        Assert-True ($createHeaderFrame.Contains('Ctrl-R rename')) 'Expected full legend (Ctrl-R rename) at width=100.'
        Assert-True (-not $createHeaderFrame.Contains('^R rename')) 'Unexpected compact legend (^R rename) at width=100.'

        # ConfirmDelete prompt: no duplicate "Press 'y'" on normal height, includes '[y/N]' on short height
        $delNormalFrame = [TriV2.AnsiRenderer]::RenderFrame(
            100, 20, $sampleMatches, 0, 0, $emptyBuf, 'C:\tries', $null, $true,
            [TriV2.PickerMode]::ConfirmDelete, '2026-05-01-sample', [string[]]@('2026-05-01-sample'), $noMarks,
            $emptyBuf, $null, $emptyBuf, $null, 'C:\projects', $null
        )
        Assert-True (-not $delNormalFrame.Contains("Press 'y'")) "Unexpected duplicate Press 'y' text in ConfirmDelete normal height."
        Assert-True ($delNormalFrame.Contains('y confirm delete')) 'Missing footer confirm hint on normal height.'

        $delShortFrame = [TriV2.AnsiRenderer]::RenderFrame(
            100, 3, $sampleMatches, 0, 0, $emptyBuf, 'C:\tries', $null, $true,
            [TriV2.PickerMode]::ConfirmDelete, '2026-05-01-sample', [string[]]@('2026-05-01-sample'), $noMarks,
            $emptyBuf, $null, $emptyBuf, $null, 'C:\projects', $null
        )
        Assert-True ($delShortFrame.Contains('[y/N]')) 'Expected [y/N] prompt suffix on short height (no footer line 2).'

        # WARN: toast still renders even when delete marks are non-empty
        $marks = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
        [void]$marks.Add('2026-05-01-sample')
        $warnWithMarksFrame = [TriV2.AnsiRenderer]::RenderFrame(
            120, 20, $sampleMatches, 0, 0, $emptyBuf, 'C:\tries', $null, $true,
            [TriV2.PickerMode]::Browse, $null, $null, $marks,
            $emptyBuf, $null, $emptyBuf, $null, 'C:\projects', 'WARN: Clear marks first'
        )
        Assert-True ($warnWithMarksFrame.Contains("${esc}[1;33m  Clear marks first${esc}[0m")) 'WARN toast did not render when delete marks were non-empty.'

        # LineBuffer.MoveWordLeft() / MoveWordRight() symmetry on '2026-12-01-api'
        $wbuf = New-Object TriV2.LineBuffer('2026-12-01-api')
        Assert-Equal $wbuf.Cursor 14
        $leftStops = New-Object 'System.Collections.Generic.List[int]'
        $wbuf.MoveWordLeft(); $leftStops.Add($wbuf.Cursor)
        $wbuf.MoveWordLeft(); $leftStops.Add($wbuf.Cursor)
        $wbuf.MoveWordLeft(); $leftStops.Add($wbuf.Cursor)
        $wbuf.MoveWordLeft(); $leftStops.Add($wbuf.Cursor)
        Assert-ArrayEqual $leftStops.ToArray() @(11, 8, 5, 0)
        $wbuf.MoveWordLeft(); Assert-Equal $wbuf.Cursor 0

        $rightStops = New-Object 'System.Collections.Generic.List[int]'
        $wbuf.MoveWordRight(); $rightStops.Add($wbuf.Cursor)
        $wbuf.MoveWordRight(); $rightStops.Add($wbuf.Cursor)
        $wbuf.MoveWordRight(); $rightStops.Add($wbuf.Cursor)
        $wbuf.MoveWordRight(); $rightStops.Add($wbuf.Cursor)
        Assert-ArrayEqual $rightStops.ToArray() @(5, 8, 11, 14)
        $wbuf.MoveWordRight(); Assert-Equal $wbuf.Cursor 14

        # CopyDirectoryNoReparse preserves Hidden, ReadOnly, and LastWriteTimeUtc on root & nested subdirectories
        $metaBase = Join-Path $scratch 'copy-dir-meta'
        $metaSrc = Join-Path $metaBase 'src'
        $metaNested = Join-Path $metaSrc 'nested'
        [void][IO.Directory]::CreateDirectory($metaNested)
        [IO.File]::WriteAllText((Join-Path $metaNested 'payload.txt'), 'ok')
        $rootStamp = New-Object datetime(2021, 2, 3, 4, 5, 6, [DateTimeKind]::Utc)
        $nestedStamp = New-Object datetime(2022, 3, 4, 5, 6, 7, [DateTimeKind]::Utc)
        [IO.Directory]::SetLastWriteTimeUtc($metaNested, $nestedStamp)
        [IO.File]::SetAttributes($metaNested, ([IO.File]::GetAttributes($metaNested) -bor [IO.FileAttributes]::Hidden -bor [IO.FileAttributes]::ReadOnly))
        [IO.Directory]::SetLastWriteTimeUtc($metaSrc, $rootStamp)
        [IO.File]::SetAttributes($metaSrc, ([IO.File]::GetAttributes($metaSrc) -bor [IO.FileAttributes]::Hidden -bor [IO.FileAttributes]::ReadOnly))

        $metaDst = Join-Path $metaBase 'dst'
        try {
            [TriV2.Engine]::CopyDirectoryNoReparse($metaSrc, $metaDst)
            $dstNested = Join-Path $metaDst 'nested'
            foreach ($pair in @(
                @{ Dir = $metaDst; Stamp = $rootStamp; Label = 'root' },
                @{ Dir = $dstNested; Stamp = $nestedStamp; Label = 'nested' }
            )) {
                $attrs = [IO.File]::GetAttributes($pair.Dir)
                Assert-True (($attrs -band [IO.FileAttributes]::Hidden) -ne 0) "Hidden attribute not preserved on $($pair.Label) directory."
                Assert-True (($attrs -band [IO.FileAttributes]::ReadOnly) -ne 0) "ReadOnly attribute not preserved on $($pair.Label) directory."
                Assert-Equal ([IO.Directory]::GetLastWriteTimeUtc($pair.Dir)) $pair.Stamp
            }
        } finally {
            foreach ($dirToClean in @($metaSrc, $metaDst)) {
                if ([IO.Directory]::Exists($dirToClean)) {
                    try { [TriV2.Engine]::DeleteDirectorySafe($dirToClean) } catch {}
                }
            }
        }

        # LoadItems detectWorktrees toggle ($false vs $true)
        $wtToggleRoot = Join-Path $scratch 'loaditems-wt-toggle'
        $fakeWtDir = Join-Path $wtToggleRoot '2026-01-01-fake-wt'
        [void][IO.Directory]::CreateDirectory($fakeWtDir)
        [IO.File]::WriteAllText((Join-Path $fakeWtDir '.git'), 'gitdir: C:/dummy/worktrees/fake')

        $noDetect = @([TriV2.Engine]::LoadItems($wtToggleRoot, $null, $false))
        Assert-Equal $noDetect.Length 1
        Assert-Equal $noDetect[0].IsWorktree $false

        $withDetect = @([TriV2.Engine]::LoadItems($wtToggleRoot, $null, $true))
        Assert-Equal $withDetect.Length 1
        Assert-Equal $withDetect[0].IsWorktree $true

        # 10-argument Pick overload exists on TriV2.Engine
        $pick10 = @([TriV2.Engine].GetMethods() | Where-Object { $_.Name -eq 'Pick' -and $_.GetParameters().Length -eq 10 })
        Assert-Equal $pick10.Count 1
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
