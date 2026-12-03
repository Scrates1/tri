function Expand-TriHomePath {
    param([string]$Path)
    if ([string]::IsNullOrEmpty($Path)) { return $Path }
    $trimmed = $Path.Trim()
    if ($trimmed -eq '~') { return $HOME }
    if ($trimmed.StartsWith('~/') -or $trimmed.StartsWith('~\')) {
        $rest = $trimmed.Substring(2)
        if ([string]::IsNullOrEmpty($rest)) { return $HOME }
        return (Join-Path $HOME $rest)
    }
    return $trimmed
}

function Get-TriRoot {
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { $Path = $env:TRI_PATH }
    if ([string]::IsNullOrWhiteSpace($Path)) { $Path = Join-Path $HOME 'src/tries' }
    $Path = Expand-TriHomePath $Path
    $provider = $null
    $drive = $null
    $fullPath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path, [ref]$provider, [ref]$drive)
    if ($provider.Name -ne 'FileSystem') { throw 'The project root must be a filesystem directory.' }
    if ([IO.File]::Exists($fullPath)) { throw "The project root is a file: $fullPath" }
    return $fullPath
}

function Get-TriGraduateRoot {
    param([string]$Destination, [string]$Root)
    $target = $Destination
    if ([string]::IsNullOrWhiteSpace($target)) { $target = $env:TRI_GRADUATE_PATH }
    if ([string]::IsNullOrWhiteSpace($target)) {
        $resolvedRoot = if ([string]::IsNullOrWhiteSpace($Root)) { Get-TriRoot } else { $Root }
        $trimmedRoot = $resolvedRoot.Trim().TrimEnd('\', '/')
        $parent = $null
        if ($trimmedRoot -notmatch '^[a-zA-Z]:$') {
            $parent = Split-Path -Parent $resolvedRoot
        }
        if ([string]::IsNullOrWhiteSpace($parent)) {
            $target = $HOME
        } else {
            $target = $parent
        }
    }
    $target = Expand-TriHomePath $target
    $provider = $null
    $drive = $null
    $fullPath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($target, [ref]$provider, [ref]$drive)
    if ($provider.Name -ne 'FileSystem') { throw 'The graduate destination must be a filesystem directory.' }
    if ([IO.File]::Exists($fullPath)) { throw "The graduate destination is a file: $fullPath" }
    return $fullPath
}

function ConvertTo-TriName {
    param(
        [Parameter(Mandatory=$true)][AllowEmptyString()][string]$Name,
        [switch]$PreserveSpaces
    )
    Initialize-TriEngine
    $normalized = ''
    $err = ''
    if (-not [TriV2.ProjectValidator]::ValidateName($Name, [bool]$PreserveSpaces, [ref]$normalized, [ref]$err)) {
        throw $err
    }
    return $normalized
}

function Get-TriDatedName {
    param([string]$Name)
    Initialize-TriEngine
    $dated = ''
    $err = ''
    if (-not [TriV2.ProjectValidator]::ResolveDatedName($Name, [ref]$dated, [ref]$err)) {
        throw $err
    }
    return $dated
}

function Read-TriVisits {
    param([string]$Root, [switch]$Strict)
    $visits = @{}
    $stateFile = Join-Path $Root '.tri.json'
    if (-not [IO.File]::Exists($stateFile)) { return $visits }
    try {
        $rawText = $null
        $maxRetries = 5
        for ($attempt = 0; $attempt -le $maxRetries; $attempt++) {
            try {
                $rawText = [IO.File]::ReadAllText($stateFile)
                break
            } catch [IO.FileNotFoundException] {
                return $visits
            } catch [IO.IOException], [UnauthorizedAccessException] {
                if ($attempt -eq $maxRetries) { throw }
                Start-Sleep -Milliseconds 20
            }
        }
        $state = $rawText | ConvertFrom-Json -ErrorAction Stop
        if ($null -eq $state -or $state.Version -ne 1 -or $null -eq $state.Visits) { throw 'Unknown metadata format.' }
        foreach ($property in $state.Visits.PSObject.Properties) {
            try {
                # Newer PowerShell converts ISO JSON strings to DateTime automatically.
                # Do not round-trip those values through a culture-specific string.
                if ($property.Value -is [datetime]) {
                    $dtVal = $property.Value
                    if ($dtVal.Kind -eq [DateTimeKind]::Unspecified) {
                        $visits[$property.Name] = [datetime]::SpecifyKind($dtVal, [DateTimeKind]::Utc)
                    } else {
                        $visits[$property.Name] = $dtVal.ToUniversalTime()
                    }
                } else {
                    $visits[$property.Name] = [datetime]::Parse(
                        [string]$property.Value,
                        [Globalization.CultureInfo]::InvariantCulture,
                        ([Globalization.DateTimeStyles]::AssumeUniversal -bor [Globalization.DateTimeStyles]::AdjustToUniversal)
                    )
                }
            } catch {
                if ($Strict) { throw }
            }
        }
    } catch {
        $visits = @{}
        if ($Strict) { throw "Cannot read $stateFile. Existing metadata was preserved. $($_.Exception.Message)" }
    }
    return $visits
}

function Update-TriVisits {
    param(
        [Parameter(Mandatory=$true)][string]$Root,
        [Parameter(Mandatory=$true)][scriptblock]$Action,
        [switch]$RequireExisting
    )
    $stateFile = Join-Path $Root '.tri.json'
    if ($RequireExisting -and -not [IO.File]::Exists($stateFile)) { return }
    $lockHandle = $null
    $tempFile = $null
    try {
        $lockFile = Join-Path $Root '.tri.lock'
        for ($attempt = 0; $attempt -lt 20; $attempt++) {
            try {
                $lockHandle = [IO.File]::Open($lockFile, [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
                break
            } catch [IO.IOException] {
                Start-Sleep -Milliseconds 50
            }
        }
        if ($null -eq $lockHandle) { throw 'Another tri process is updating recent projects.' }
        if ($RequireExisting -and -not [IO.File]::Exists($stateFile)) { return }
        $visits = Read-TriVisits -Root $Root -Strict
        $shouldWrite = & $Action $visits
        if ($shouldWrite -is [bool] -and -not $shouldWrite) { return }
        $serialized = @{}
        foreach ($key in $visits.Keys) { $serialized[$key] = $visits[$key].ToString('o') }
        $json = @{ Version = 1; Visits = $serialized } | ConvertTo-Json -Depth 4
        $tempFile = Join-Path $Root ('.tri.' + [guid]::NewGuid().ToString('N') + '.tmp')
        [IO.File]::WriteAllText($tempFile, $json, (New-Object Text.UTF8Encoding($false)))
        $maxRetries = 5
        for ($attempt = 0; $attempt -le $maxRetries; $attempt++) {
            try {
                if ([IO.File]::Exists($stateFile)) { [IO.File]::Replace($tempFile, $stateFile, [NullString]::Value) }
                else { [IO.File]::Move($tempFile, $stateFile) }
                break
            } catch [IO.IOException], [UnauthorizedAccessException] {
                if ($attempt -eq $maxRetries) { throw }
                Start-Sleep -Milliseconds 20
            }
        }
    } finally {
        if ($null -ne $lockHandle) { $lockHandle.Dispose() }
        if ($tempFile -and [IO.File]::Exists($tempFile)) {
            try { [IO.File]::Delete($tempFile) } catch {}
        }
    }
}

function Save-TriVisit {
    param([string]$Root, [string]$Name)
    Initialize-TriEngine
    Update-TriVisits -Root $Root -Action {
        param($visits)
        if ($visits.Count -gt 0) {
            $staleKeys = [TriV2.Engine]::FindStaleVisitKeys($Root, $visits.Keys, $Name)
            if ($null -ne $staleKeys) {
                foreach ($stale in $staleKeys) {
                    $visits.Remove($stale)
                }
            }
        }
        $visits.Remove($Name)
        $visits[$Name] = [datetime]::UtcNow
        return $true
    }
}

function Remove-TriVisit {
    param([string]$Root, [string]$Name)
    Update-TriVisits -Root $Root -RequireExisting -Action {
        param($visits)
        if (-not $visits.ContainsKey($Name)) { return $false }
        $visits.Remove($Name)
        return $true
    }
}

function Rename-TriVisit {
    param([string]$Root, [string]$OldName, [string]$NewName)
    Update-TriVisits -Root $Root -Action {
        param($visits)
        $timestamp = if ($visits.ContainsKey($OldName)) { $visits[$OldName] } else { [datetime]::UtcNow }
        $visits.Remove($OldName)
        $visits.Remove($NewName)
        $visits[$NewName] = $timestamp
        return $true
    }
}

function Initialize-TriEngine {
    if ('TriV2.Engine' -as [type]) { return }
    $sourceFiles = @(Get-TriEngineSourceFiles)
    $runtimeTag = Get-TriRuntimeTag
    $hash = Get-TriEngineHash -SourceFiles $sourceFiles
    $dllName = "Tri.Engine.$runtimeTag.$hash.dll"

    $bundledDll = Join-Path $script:ModuleRoot "bin/$dllName"
    $localAppData = [Environment]::GetFolderPath('LocalApplicationData')
    $cacheDir = if ($localAppData) { Join-Path $localAppData 'Tri/cache' } else { '' }
    $cacheDll = if ($cacheDir) { Join-Path $cacheDir $dllName } else { '' }

    foreach ($candidate in @($bundledDll, $cacheDll)) {
        if (-not $candidate -or -not [IO.File]::Exists($candidate)) { continue }
        try {
            [void][System.Reflection.Assembly]::LoadFrom($candidate)
            if ('TriV2.Engine' -as [type]) { return }
        } catch {
            # Ignore corrupt or incompatible cached assembly and fall through to recompile.
        }
    }

    if ($cacheDll) {
        try {
            Build-TriEngineAssembly -SourceFiles $sourceFiles -OutputPath $cacheDll
            try {
                foreach ($oldFile in [IO.Directory]::GetFiles($cacheDir, "Tri.Engine.$runtimeTag.*.dll")) {
                    if ([IO.Path]::GetFileName($oldFile) -ne $dllName) {
                        try { [IO.File]::Delete($oldFile) } catch {}
                    }
                }
            } catch {}
            [void][System.Reflection.Assembly]::LoadFrom($cacheDll)
            if ('TriV2.Engine' -as [type]) { return }
        } catch {
            # Fall back to in-memory compilation if cache directory is read-only or restricted.
        }
    }

    Add-Type -LiteralPath $sourceFiles -ErrorAction Stop
}
