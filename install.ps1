[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0

$sourceModule = Join-Path $PSScriptRoot 'TryWindows'
$documents = [Environment]::GetFolderPath('MyDocuments')
if (-not $documents) { throw 'Cannot locate the current user Documents directory.' }
$manifest = Test-ModuleManifest ([WildcardPattern]::Escape((Join-Path $sourceModule 'TryWindows.psd1')))
$version = $manifest.Version.ToString()

$sourceEngine = Join-Path $sourceModule 'Engine.cs'
$sha = [System.Security.Cryptography.SHA256]::Create()
try {
    $engineHash = ([BitConverter]::ToString($sha.ComputeHash([IO.File]::ReadAllBytes($sourceEngine))).Replace('-', '').ToLowerInvariant()).Substring(0, 12)
} finally {
    $sha.Dispose()
}

$currentEdition = if ($PSVersionTable.ContainsKey('PSEdition') -and $PSVersionTable.PSEdition -eq 'Core') { 'Core' } else { 'Desktop' }
$targets = @(
    @{ ShellDirectory = 'PowerShell'; Edition = 'Core'; Command = 'pwsh' },
    @{ ShellDirectory = 'WindowsPowerShell'; Edition = 'Desktop'; Command = 'powershell' }
)

$childPrecompileScript = @'
$ErrorActionPreference = 'Stop'
$major = [Environment]::Version.Major
$tag = if ($PSVersionTable.ContainsKey('PSEdition') -and $PSVersionTable.PSEdition -eq 'Core') { 'netcore' + $major } else { 'netfx' + $major }
$dllName = "TryWindows.Engine.$tag.$($env:TRY_BUILD_HASH).dll"
$binDir = $env:TRY_BUILD_BIN
$dllPath = Join-Path $binDir $dllName
$tempDll = Join-Path $binDir ('.' + [IO.Path]::GetFileNameWithoutExtension($dllName) + '.' + [guid]::NewGuid().ToString('N') + '.tmp.dll')
try {
    [void][IO.Directory]::CreateDirectory($binDir)
    Add-Type -LiteralPath $env:TRY_BUILD_SRC -OutputAssembly $tempDll -OutputType Library -ErrorAction Stop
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
    Write-Output $dllName
} finally {
    if ([IO.File]::Exists($tempDll)) {
        try { [IO.File]::Delete($tempDll) } catch {}
    }
}
'@

foreach ($target in $targets) {
    $shellDirectory = $target.ShellDirectory
    $moduleParent = Join-Path $documents "$shellDirectory/Modules/TryWindows"
    $destination = Join-Path $moduleParent $version
    [void][IO.Directory]::CreateDirectory($destination)
    foreach ($entry in Get-ChildItem -LiteralPath $sourceModule -Force) {
        if ($entry.Name -eq 'bin') { continue }
        Copy-Item -LiteralPath $entry.FullName -Destination $destination -Recurse -Force
    }
    foreach ($notice in @('LICENSE', 'THIRD-PARTY-NOTICES.md')) {
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot $notice) -Destination $destination -Force
    }

    $binDir = Join-Path $destination 'bin'
    $destEngine = Join-Path $destination 'Engine.cs'
    try {
        [void][IO.Directory]::CreateDirectory($binDir)
        if ($currentEdition -eq $target.Edition) {
            $major = [Environment]::Version.Major
            $runtimeTag = if ($currentEdition -eq 'Core') { 'netcore' + $major } else { 'netfx' + $major }
            $dllName = "TryWindows.Engine.$runtimeTag.$engineHash.dll"
            $dllPath = Join-Path $binDir $dllName
            $tempDll = Join-Path $binDir ('.' + [IO.Path]::GetFileNameWithoutExtension($dllName) + '.' + [guid]::NewGuid().ToString('N') + '.tmp.dll')
            try {
                Add-Type -LiteralPath $destEngine -OutputAssembly $tempDll -OutputType Library -ErrorAction Stop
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
            $prevSrc = $env:TRY_BUILD_SRC
            $prevBin = $env:TRY_BUILD_BIN
            $prevHash = $env:TRY_BUILD_HASH
            try {
                $env:TRY_BUILD_SRC = $destEngine
                $env:TRY_BUILD_BIN = $binDir
                $env:TRY_BUILD_HASH = $engineHash
                $encodedCommand = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($childPrecompileScript))
                $prevEap = $ErrorActionPreference
                $builtLines = @()
                $childExitCode = 1
                try {
                    $ErrorActionPreference = 'Continue'
                    $builtLines = @(& $shellCmd.Source -NoProfile -NonInteractive -EncodedCommand $encodedCommand 2>$null)
                    $childExitCode = $LASTEXITCODE
                } finally {
                    $ErrorActionPreference = $prevEap
                }
                $builtDllName = if ($builtLines.Count -gt 0) { ([string]$builtLines[$builtLines.Count - 1]).Trim() } else { '' }
                if ($childExitCode -ne 0 -or [string]::IsNullOrWhiteSpace($builtDllName) -or [IO.Path]::GetFileName($builtDllName) -ne $builtDllName -or -not [IO.File]::Exists((Join-Path $binDir $builtDllName))) {
                    throw "Precompile failed with exit code $childExitCode."
                }
                Write-Host "Installed $destination (precompiled $builtDllName)"
            } finally {
                $env:TRY_BUILD_SRC = $prevSrc
                $env:TRY_BUILD_BIN = $prevBin
                $env:TRY_BUILD_HASH = $prevHash
            }
        }
    } catch {
        Write-Warning "Installed $destination, but skipped precompiling $($target.Command) engine: $($_.Exception.Message)"
    }
}

$currentShellDirectory = if ($currentEdition -eq 'Core') { 'PowerShell' } else { 'WindowsPowerShell' }
Import-Module ([WildcardPattern]::Escape((Join-Path $documents "$currentShellDirectory/Modules/TryWindows/$version/TryWindows.psd1"))) -Force
Write-Host 'Ready. Run tri help or tri. New PowerShell windows discover tri automatically.'
Write-Host 'No profile, PATH, execution-policy, or administrator changes were required.'
