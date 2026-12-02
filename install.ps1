[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0

$sourceModule = Join-Path $PSScriptRoot 'Tri'
$documents = [Environment]::GetFolderPath('MyDocuments')
if (-not $documents) { throw 'Cannot locate the current user Documents directory.' }
$manifest = Test-ModuleManifest ([WildcardPattern]::Escape((Join-Path $sourceModule 'Tri.psd1')))
$version = $manifest.Version.ToString()

$sourceEngineDir = Join-Path $sourceModule 'Engine'
if (-not [IO.Directory]::Exists($sourceEngineDir)) {
    throw "Engine source directory not found: $sourceEngineDir"
}
$sourceEngineFiles = @(Get-ChildItem -LiteralPath $sourceEngineDir -Filter '*.cs' | Sort-Object Name | Select-Object -ExpandProperty FullName)
if ($sourceEngineFiles.Count -eq 0) {
    throw "No C# source files found in: $sourceEngineDir"
}

$sha = [System.Security.Cryptography.SHA256]::Create()
$ms = New-Object System.IO.MemoryStream
$utf8 = New-Object System.Text.UTF8Encoding($false)
try {
    $sortedSourceFiles = @($sourceEngineFiles | Sort-Object { [IO.Path]::GetFileName($_) })
    foreach ($filePath in $sortedSourceFiles) {
        $nameBytes = $utf8.GetBytes([IO.Path]::GetFileName($filePath))
        $ms.Write($nameBytes, 0, $nameBytes.Length)
        $ms.WriteByte(0)
        $contentBytes = [IO.File]::ReadAllBytes($filePath)
        $lenBytes = $utf8.GetBytes($contentBytes.Length.ToString([Globalization.CultureInfo]::InvariantCulture))
        $ms.Write($lenBytes, 0, $lenBytes.Length)
        $ms.WriteByte(0)
        if ($contentBytes.Length -gt 0) {
            $ms.Write($contentBytes, 0, $contentBytes.Length)
        }
        $ms.WriteByte(0)
    }
    $ms.Position = 0
    $engineHash = ([BitConverter]::ToString($sha.ComputeHash($ms)).Replace('-', '').ToLowerInvariant()).Substring(0, 12)
} finally {
    $ms.Dispose()
    $sha.Dispose()
}

$currentEdition = if ($PSVersionTable.ContainsKey('PSEdition') -and $PSVersionTable.PSEdition -eq 'Core') { 'Core' } else { 'Desktop' }
$targets = @(
    @{ ShellDirectory = 'PowerShell'; Edition = 'Core'; Command = 'pwsh' },
    @{ ShellDirectory = 'WindowsPowerShell'; Edition = 'Desktop'; Command = 'powershell' }
)

$childPrecompileScript = @'
$ErrorActionPreference = 'Stop'
$tempDll = $null
try {
    $major = [Environment]::Version.Major
    $tag = if ($PSVersionTable.ContainsKey('PSEdition') -and $PSVersionTable.PSEdition -eq 'Core') { 'netcore' + $major } else { 'netfx' + $major }
    $dllName = "Tri.Engine.$tag.$($env:TRI_BUILD_HASH).dll"
    $binDir = $env:TRI_BUILD_BIN
    $srcDir = $env:TRI_BUILD_SRC_DIR
    $srcFiles = @(Get-ChildItem -LiteralPath $srcDir -Filter '*.cs' | Sort-Object Name | Select-Object -ExpandProperty FullName)
    if ($srcFiles.Count -eq 0) { throw "No C# source files found in: $srcDir" }
    $dllPath = Join-Path $binDir $dllName
    $tempDll = Join-Path $binDir ('.' + [IO.Path]::GetFileNameWithoutExtension($dllName) + '.' + [guid]::NewGuid().ToString('N') + '.tmp.dll')
    [void][IO.Directory]::CreateDirectory($binDir)
    Add-Type -LiteralPath $srcFiles -OutputAssembly $tempDll -OutputType Library -ErrorAction Stop
    $maxRetries = 5
    for ($attempt = 0; $attempt -le $maxRetries; $attempt++) {
        try {
            if ([IO.File]::Exists($dllPath)) { [IO.File]::Replace($tempDll, $dllPath, [NullString]::Value) }
            else { [IO.File]::Move($tempDll, $dllPath) }
            break
        } catch [IO.IOException], [UnauthorizedAccessException] {
            if ($attempt -eq $maxRetries) {
                if (-not [IO.File]::Exists($dllPath)) { throw }
                break
            }
            Start-Sleep -Milliseconds 20
        }
    }
    foreach ($oldFile in [IO.Directory]::GetFiles($binDir, '*.dll')) {
        if ([IO.Path]::GetFileName($oldFile) -ne $dllName) {
            try { [IO.File]::Delete($oldFile) } catch {}
        }
    }
    Write-Output ('OK:' + $dllName)
} catch {
    Write-Output ('ERR:' + $_.Exception.Message)
    exit 1
} finally {
    if ($tempDll -and [IO.File]::Exists($tempDll)) {
        try { [IO.File]::Delete($tempDll) } catch {}
    }
}
'@

foreach ($target in $targets) {
    $shellDirectory = $target.ShellDirectory
    $moduleParent = Join-Path $documents "$shellDirectory/Modules/Tri"
    $destination = Join-Path $moduleParent $version
    [void][IO.Directory]::CreateDirectory($destination)

    $destEngineDir = Join-Path $destination 'Engine'
    if ([IO.Directory]::Exists($destEngineDir)) {
        Remove-Item -LiteralPath $destEngineDir -Recurse -Force
    }
    $legacyEngineFile = Join-Path $destination 'Engine.cs'
    if ([IO.File]::Exists($legacyEngineFile)) {
        Remove-Item -LiteralPath $legacyEngineFile -Force
    }

    foreach ($entry in Get-ChildItem -LiteralPath $sourceModule -Force) {
        if ($entry.Name -eq 'bin') { continue }
        Copy-Item -LiteralPath $entry.FullName -Destination $destination -Recurse -Force
    }
    foreach ($notice in @('LICENSE', 'THIRD-PARTY-NOTICES.md')) {
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot $notice) -Destination $destination -Force
    }

    $binDir = Join-Path $destination 'bin'
    $destEngineFiles = @(Get-ChildItem -LiteralPath $destEngineDir -Filter '*.cs' | Sort-Object Name | Select-Object -ExpandProperty FullName)
    try {
        [void][IO.Directory]::CreateDirectory($binDir)
        if ($currentEdition -eq $target.Edition) {
            $major = [Environment]::Version.Major
            $runtimeTag = if ($currentEdition -eq 'Core') { 'netcore' + $major } else { 'netfx' + $major }
            $dllName = "Tri.Engine.$runtimeTag.$engineHash.dll"
            $dllPath = Join-Path $binDir $dllName
            $tempDll = Join-Path $binDir ('.' + [IO.Path]::GetFileNameWithoutExtension($dllName) + '.' + [guid]::NewGuid().ToString('N') + '.tmp.dll')
            try {
                Add-Type -LiteralPath $destEngineFiles -OutputAssembly $tempDll -OutputType Library -ErrorAction Stop
                $maxRetries = 5
                for ($attempt = 0; $attempt -le $maxRetries; $attempt++) {
                    try {
                        if ([IO.File]::Exists($dllPath)) { [IO.File]::Replace($tempDll, $dllPath, [NullString]::Value) }
                        else { [IO.File]::Move($tempDll, $dllPath) }
                        break
                    } catch [IO.IOException], [UnauthorizedAccessException] {
                        if ($attempt -eq $maxRetries) {
                            if (-not [IO.File]::Exists($dllPath)) { throw }
                            break
                        }
                        Start-Sleep -Milliseconds 20
                    }
                }
                foreach ($oldFile in [IO.Directory]::GetFiles($binDir, '*.dll')) {
                    if ([IO.Path]::GetFileName($oldFile) -ne $dllName) {
                        try { [IO.File]::Delete($oldFile) } catch {}
                    }
                }
            } finally {
                if ([IO.File]::Exists($tempDll)) {
                    try { [IO.File]::Delete($tempDll) } catch {}
                }
            }
            Write-Host "Installed $destination (precompiled $dllName)"
        } else {
            $shellCmd = Get-Command $target.Command -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
            if (-not $shellCmd) {
                Write-Host "Installed $destination (skipped precompile: $($target.Command) not found)"
                continue
            }
            $prevSrcDir = $env:TRI_BUILD_SRC_DIR
            $prevBin = $env:TRI_BUILD_BIN
            $prevHash = $env:TRI_BUILD_HASH
            try {
                $env:TRI_BUILD_SRC_DIR = $destEngineDir
                $env:TRI_BUILD_BIN = $binDir
                $env:TRI_BUILD_HASH = $engineHash
                $encodedCommand = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($childPrecompileScript))
                $prevEap = $ErrorActionPreference
                $outputLines = @()
                $childExitCode = 1
                try {
                    $ErrorActionPreference = 'Continue'
                    $outputLines = @(& $shellCmd.Source -NoProfile -NonInteractive -EncodedCommand $encodedCommand 2>&1)
                    $childExitCode = $LASTEXITCODE
                } finally {
                    $ErrorActionPreference = $prevEap
                }
                $textLines = @(
                    $outputLines | ForEach-Object {
                        if ($_ -is [System.Management.Automation.ErrorRecord]) {
                            $_.Exception.Message
                        } else {
                            [string]$_
                        }
                    } | ForEach-Object { $_.Trim() } | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }
                )
                $okLine = @($textLines | Where-Object { $_.StartsWith('OK:') }) | Select-Object -Last 1
                $builtDllName = if ($okLine) { $okLine.Substring(3).Trim() } else { '' }
                if ($childExitCode -ne 0 -or [string]::IsNullOrWhiteSpace($builtDllName) -or [IO.Path]::GetFileName($builtDllName) -ne $builtDllName -or -not [IO.File]::Exists((Join-Path $binDir $builtDllName))) {
                    $errLine = @($textLines | Where-Object { $_.StartsWith('ERR:') }) | Select-Object -Last 1
                    $detail = if ($errLine) {
                        $errLine.Substring(4).Trim()
                    } elseif ($textLines.Count -gt 0) {
                        $textLines[$textLines.Count - 1]
                    } else {
                        ''
                    }
                    if ($detail) {
                        throw "Precompile failed with exit code $childExitCode. $detail"
                    }
                    throw "Precompile failed with exit code $childExitCode."
                }
                foreach ($oldFile in [IO.Directory]::GetFiles($binDir, '*.dll')) {
                    if ([IO.Path]::GetFileName($oldFile) -ne $builtDllName) {
                        try { [IO.File]::Delete($oldFile) } catch {}
                    }
                }
                Write-Host "Installed $destination (precompiled $builtDllName)"
            } finally {
                $env:TRI_BUILD_SRC_DIR = $prevSrcDir
                $env:TRI_BUILD_BIN = $prevBin
                $env:TRI_BUILD_HASH = $prevHash
            }
        }
    } catch {
        Write-Warning "Installed $destination, but skipped precompiling $($target.Command) engine: $($_.Exception.Message)"
    }
}

$currentShellDirectory = if ($currentEdition -eq 'Core') { 'PowerShell' } else { 'WindowsPowerShell' }
Import-Module ([WildcardPattern]::Escape((Join-Path $documents "$currentShellDirectory/Modules/Tri/$version/Tri.psd1"))) -Force
Write-Host 'Ready. Run tri help or tri. New PowerShell windows discover tri automatically.'
Write-Host 'No profile, PATH, execution-policy, or administrator changes were required.'
