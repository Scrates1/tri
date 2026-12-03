function Get-TriRuntimeTag {
    $major = [Environment]::Version.Major
    if ($PSVersionTable.ContainsKey('PSEdition') -and $PSVersionTable.PSEdition -eq 'Core') {
        return ('netcore' + $major)
    }
    return ('netfx' + $major)
}

function Get-TriEngineSourceFiles {
    param(
        [string]$EngineDir
    )
    if ([string]::IsNullOrWhiteSpace($EngineDir)) {
        if (Test-Path Variable:\script:ModuleRoot) {
            $EngineDir = Join-Path $script:ModuleRoot 'Engine'
        } else {
            throw 'Engine source directory was not specified.'
        }
    }
    if (-not [IO.Directory]::Exists($EngineDir)) {
        throw "Engine source directory not found: $EngineDir"
    }
    $found = [IO.Directory]::GetFiles($EngineDir, '*.cs')
    $list = New-Object 'System.Collections.Generic.List[string]'
    foreach ($filePath in $found) {
        if ($filePath.EndsWith('.cs', [StringComparison]::OrdinalIgnoreCase)) {
            $list.Add($filePath)
        }
    }
    if ($list.Count -eq 0) {
        throw "No C# source files found in: $EngineDir"
    }
    [string[]]$files = $list.ToArray()
    [string[]]$names = New-Object 'string[]' $files.Length
    for ($i = 0; $i -lt $files.Length; $i++) {
        $names[$i] = [IO.Path]::GetFileName($files[$i])
    }
    [Array]::Sort($names, $files, [StringComparer]::Ordinal)
    return $files
}

function Get-TriEngineHash {
    param(
        [string[]]$SourceFiles,
        [string]$EngineDir
    )
    if ($null -eq $SourceFiles -or $SourceFiles.Count -eq 0) {
        $SourceFiles = @(Get-TriEngineSourceFiles -EngineDir $EngineDir)
    }
    [string[]]$sorted = New-Object 'string[]' $SourceFiles.Count
    [string[]]$names = New-Object 'string[]' $SourceFiles.Count
    for ($i = 0; $i -lt $SourceFiles.Count; $i++) {
        $sorted[$i] = [string]$SourceFiles[$i]
        $names[$i] = [IO.Path]::GetFileName($sorted[$i])
    }
    [Array]::Sort($names, $sorted, [StringComparer]::Ordinal)

    $sha = [System.Security.Cryptography.SHA256]::Create()
    $ms = New-Object System.IO.MemoryStream
    $utf8 = New-Object System.Text.UTF8Encoding($false)
    try {
        for ($i = 0; $i -lt $sorted.Length; $i++) {
            $nameBytes = $utf8.GetBytes($names[$i])
            $ms.Write($nameBytes, 0, $nameBytes.Length)
            $ms.WriteByte(0)
            $contentBytes = [IO.File]::ReadAllBytes($sorted[$i])
            $lenBytes = $utf8.GetBytes($contentBytes.Length.ToString([Globalization.CultureInfo]::InvariantCulture))
            $ms.Write($lenBytes, 0, $lenBytes.Length)
            $ms.WriteByte(0)
            if ($contentBytes.Length -gt 0) {
                $ms.Write($contentBytes, 0, $contentBytes.Length)
            }
            $ms.WriteByte(0)
        }
        $ms.Position = 0
        $hashBytes = $sha.ComputeHash($ms)
        return ([BitConverter]::ToString($hashBytes).Replace('-', '').ToLowerInvariant()).Substring(0, 12)
    } finally {
        $ms.Dispose()
        $sha.Dispose()
    }
}

function Build-TriEngineAssembly {
    param(
        [Parameter(Mandatory=$true)][string[]]$SourceFiles,
        [Parameter(Mandatory=$true)][Alias('TargetDll')][string]$OutputPath
    )
    $outputDir = [IO.Path]::GetDirectoryName($OutputPath)
    if ($outputDir) { [void][IO.Directory]::CreateDirectory($outputDir) }
    $tempDll = Join-Path $outputDir ('.' + [IO.Path]::GetFileNameWithoutExtension($OutputPath) + '.' + [guid]::NewGuid().ToString('N') + '.tmp.dll')
    try {
        Add-Type -LiteralPath $SourceFiles -OutputAssembly $tempDll -OutputType Library -ErrorAction Stop
        $maxRetries = 5
        for ($attempt = 0; $attempt -lt $maxRetries; $attempt++) {
            try {
                if ([IO.File]::Exists($OutputPath)) {
                    [IO.File]::Replace($tempDll, $OutputPath, [NullString]::Value)
                } else {
                    [IO.File]::Move($tempDll, $OutputPath)
                }
                break
            } catch [IO.IOException], [UnauthorizedAccessException] {
                if ($attempt -eq ($maxRetries - 1)) {
                    if (-not [IO.File]::Exists($OutputPath)) { throw }
                    break
                }
                Start-Sleep -Milliseconds 20
            }
        }
    } finally {
        if ([IO.File]::Exists($tempDll)) {
            try { [IO.File]::Delete($tempDll) } catch {}
        }
    }
}
