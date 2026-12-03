[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0

$sourceModule = Join-Path $PSScriptRoot 'Tri'
$documents = [Environment]::GetFolderPath('MyDocuments')
if (-not $documents) { throw 'Cannot locate the current user Documents directory.' }
$manifest = Test-ModuleManifest ([WildcardPattern]::Escape((Join-Path $sourceModule 'Tri.psd1')))
$version = $manifest.Version.ToString()

. (Join-Path $sourceModule 'Private/EngineCache.ps1')

$sourceEngineDir = Join-Path $sourceModule 'Engine'
$sourceEngineFiles = @(Get-TriEngineSourceFiles -EngineDir $sourceEngineDir)
$engineHash = Get-TriEngineHash -SourceFiles $sourceEngineFiles

$currentEdition = if ($PSVersionTable.ContainsKey('PSEdition') -and $PSVersionTable.PSEdition -eq 'Core') { 'Core' } else { 'Desktop' }
$targets = @(
    @{ ShellDirectory = 'PowerShell'; Edition = 'Core'; Command = 'pwsh' },
    @{ ShellDirectory = 'WindowsPowerShell'; Edition = 'Desktop'; Command = 'powershell' }
)

$childPrecompileScript = @'
$ErrorActionPreference = 'Stop'
try {
    . $env:TRI_BUILD_CACHE_SCRIPT
    $tag = Get-TriRuntimeTag
    $srcDir = $env:TRI_BUILD_SRC_DIR
    $binDir = $env:TRI_BUILD_BIN
    $srcFiles = @(Get-TriEngineSourceFiles -EngineDir $srcDir)
    $hash = Get-TriEngineHash -SourceFiles $srcFiles
    $dllName = "Tri.Engine.$tag.$hash.dll"
    $dllPath = Join-Path $binDir $dllName
    Build-TriEngineAssembly -SourceFiles $srcFiles -OutputPath $dllPath
    foreach ($oldFile in [IO.Directory]::GetFiles($binDir, '*.dll')) {
        if ([IO.Path]::GetFileName($oldFile) -ne $dllName) {
            try { [IO.File]::Delete($oldFile) } catch {}
        }
    }
    Write-Output ('OK:' + $dllName)
} catch {
    Write-Output ('ERR:' + $_.Exception.Message)
    exit 1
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
    $destPrivateDir = Join-Path $destination 'Private'
    if ([IO.Directory]::Exists($destPrivateDir)) {
        Remove-Item -LiteralPath $destPrivateDir -Recurse -Force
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
    $destEngineFiles = @(Get-TriEngineSourceFiles -EngineDir $destEngineDir)
    try {
        [void][IO.Directory]::CreateDirectory($binDir)
        if ($currentEdition -eq $target.Edition) {
            $runtimeTag = Get-TriRuntimeTag
            $dllName = "Tri.Engine.$runtimeTag.$engineHash.dll"
            $dllPath = Join-Path $binDir $dllName
            Build-TriEngineAssembly -SourceFiles $destEngineFiles -OutputPath $dllPath
            foreach ($oldFile in [IO.Directory]::GetFiles($binDir, '*.dll')) {
                if ([IO.Path]::GetFileName($oldFile) -ne $dllName) {
                    try { [IO.File]::Delete($oldFile) } catch {}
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
            $prevCacheScript = $env:TRI_BUILD_CACHE_SCRIPT
            try {
                $env:TRI_BUILD_SRC_DIR = $destEngineDir
                $env:TRI_BUILD_BIN = $binDir
                $env:TRI_BUILD_CACHE_SCRIPT = Join-Path $destination 'Private/EngineCache.ps1'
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
                $env:TRI_BUILD_CACHE_SCRIPT = $prevCacheScript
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
