function Get-TriRoot {
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { $Path = $env:TRI_PATH }
    if ([string]::IsNullOrWhiteSpace($Path)) { $Path = Join-Path $HOME 'src/tries' }
    $Path = $Path.Trim()
    if ($Path -eq '~') { $Path = $HOME }
    elseif ($Path.StartsWith('~/') -or $Path.StartsWith('~\')) { $Path = Join-Path $HOME $Path.Substring(2) }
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
    $target = $target.Trim()
    if ($target -eq '~') { $target = $HOME }
    elseif ($target.StartsWith('~/') -or $target.StartsWith('~\')) { $target = Join-Path $HOME $target.Substring(2) }
    $provider = $null
    $drive = $null
    $fullPath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($target, [ref]$provider, [ref]$drive)
    if ($provider.Name -ne 'FileSystem') { throw 'The graduate destination must be a filesystem directory.' }
    if ([IO.File]::Exists($fullPath)) { throw "The graduate destination is a file: $fullPath" }
    return $fullPath
}

function ConvertTo-TriName {
    param([Parameter(Mandatory=$true)][string]$Name, [switch]$PreserveSpaces)
    $nameValue = if ($PreserveSpaces) { $Name } else { [regex]::Replace($Name.Trim(), '\s+', '-') }
    if ([string]::IsNullOrWhiteSpace($nameValue) -or $nameValue -in @('.', '..')) { throw 'Give the project a name.' }
    if ($nameValue.Length -gt 255) { throw 'A Windows directory name cannot exceed 255 characters.' }
    if ($nameValue.IndexOfAny([IO.Path]::GetInvalidFileNameChars()) -ge 0 -or $nameValue -match '[\\/]') {
        throw 'Use a directory name, without slashes or Windows filename characters such as : * ? " < > |.'
    }
    if ($nameValue -match '[. ]$' -or $nameValue -match '^(?i:CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\.|$)') {
        throw 'This name is reserved by Windows or ends in a dot.'
    }
    if ($nameValue.Equals('.tri', [StringComparison]::OrdinalIgnoreCase) -or $nameValue.StartsWith('.tri.', [StringComparison]::OrdinalIgnoreCase)) {
        throw 'This name is reserved for tri metadata.'
    }
    return $nameValue
}

function Get-TriDatedName {
    param([string]$Name)
    $safeName = ConvertTo-TriName $Name
    if ($safeName -match '^\d{4}-\d{2}-\d{2}-$') { throw 'Provide a project name after the date prefix.' }
    if (($safeName -replace '^\d{4}-\d{2}-\d{2}-','').Length -gt 120) { throw 'Use a project name of at most 120 characters, excluding the date prefix.' }
    if ($safeName -match '^\d{4}-\d{2}-\d{2}-.+') { return $safeName }
    return ('{0}-{1}' -f (Get-Date -Format 'yyyy-MM-dd'), $safeName)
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
                if ($property.Value -is [datetime]) { $visits[$property.Name] = $property.Value.ToUniversalTime() }
                else { $visits[$property.Name] = [datetime]::Parse($property.Value, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::RoundtripKind).ToUniversalTime() }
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
    Update-TriVisits -Root $Root -Action {
        param($visits)
        $staleKeys = New-Object 'System.Collections.Generic.List[string]'
        foreach ($key in @($visits.Keys)) {
            if ($key -eq $Name) { continue }
            $candidate = $null
            try { $candidate = Join-Path $Root $key } catch { $staleKeys.Add($key); continue }
            if (-not [IO.Directory]::Exists($candidate)) { $staleKeys.Add($key) }
        }
        foreach ($stale in $staleKeys) { $visits.Remove($stale) }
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

function Get-TriRuntimeTag {
    $major = [Environment]::Version.Major
    if ($PSVersionTable.ContainsKey('PSEdition') -and $PSVersionTable.PSEdition -eq 'Core') {
        return ('netcore' + $major)
    }
    return ('netfx' + $major)
}

function Get-TriEngineHash {
    param([Parameter(Mandatory=$true)][string]$SourcePath)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $bytes = [IO.File]::ReadAllBytes($SourcePath)
        $hashBytes = $sha.ComputeHash($bytes)
        return ([BitConverter]::ToString($hashBytes).Replace('-', '').ToLowerInvariant()).Substring(0, 12)
    } finally {
        $sha.Dispose()
    }
}

function Build-TriEngineAssembly {
    param(
        [Parameter(Mandatory=$true)][string]$SourcePath,
        [Parameter(Mandatory=$true)][string]$OutputPath
    )
    $outputDir = [IO.Path]::GetDirectoryName($OutputPath)
    if ($outputDir) { [void][IO.Directory]::CreateDirectory($outputDir) }
    $tempDll = Join-Path $outputDir ('.' + [IO.Path]::GetFileNameWithoutExtension($OutputPath) + '.' + [guid]::NewGuid().ToString('N') + '.tmp.dll')
    try {
        Add-Type -LiteralPath $SourcePath -OutputAssembly $tempDll -OutputType Library -ErrorAction Stop
        if ([IO.File]::Exists($OutputPath)) {
            try {
                [IO.File]::Replace($tempDll, $OutputPath, [NullString]::Value)
            } catch {
                if (-not [IO.File]::Exists($OutputPath)) { throw }
            }
        } else {
            try {
                [IO.File]::Move($tempDll, $OutputPath)
            } catch {
                if (-not [IO.File]::Exists($OutputPath)) { throw }
            }
        }
    } finally {
        if ([IO.File]::Exists($tempDll)) {
            try { [IO.File]::Delete($tempDll) } catch {}
        }
    }
}

function Initialize-TriEngine {
    if ('TriV1.Engine' -as [type]) { return }
    $engineSource = Join-Path $script:ModuleRoot 'Engine.cs'
    $runtimeTag = Get-TriRuntimeTag
    $hash = Get-TriEngineHash -SourcePath $engineSource
    $dllName = "Tri.Engine.$runtimeTag.$hash.dll"

    $bundledDll = Join-Path $script:ModuleRoot "bin/$dllName"
    $localAppData = [Environment]::GetFolderPath('LocalApplicationData')
    $cacheDir = if ($localAppData) { Join-Path $localAppData 'Tri/cache' } else { '' }
    $cacheDll = if ($cacheDir) { Join-Path $cacheDir $dllName } else { '' }

    foreach ($candidate in @($bundledDll, $cacheDll)) {
        if (-not $candidate -or -not [IO.File]::Exists($candidate)) { continue }
        try {
            [void][System.Reflection.Assembly]::LoadFrom($candidate)
            if ('TriV1.Engine' -as [type]) { return }
        } catch {
            # Ignore corrupt or incompatible cached assembly and fall through to recompile.
        }
    }

    if ($cacheDll) {
        try {
            Build-TriEngineAssembly -SourcePath $engineSource -OutputPath $cacheDll
            try {
                foreach ($oldFile in [IO.Directory]::GetFiles($cacheDir, "Tri.Engine.$runtimeTag.*.dll")) {
                    if ([IO.Path]::GetFileName($oldFile) -ne $dllName) {
                        try { [IO.File]::Delete($oldFile) } catch {}
                    }
                }
            } catch {}
            [void][System.Reflection.Assembly]::LoadFrom($cacheDll)
            if ('TriV1.Engine' -as [type]) { return }
        } catch {
            # Fall back to in-memory compilation if cache directory is read-only or restricted.
        }
    }

    Add-Type -LiteralPath $engineSource -ErrorAction Stop
}
