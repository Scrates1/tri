param([ValidateSet('Browse','Create','Cancel','Delete','MultiDelete','Rename','Graduate')][string]$Scenario = 'Browse')
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot '../TryWindows/TryWindows.psd1') -Force
$root = Join-Path $PSScriptRoot '../artifacts/interactive-scratch'
$gradRoot = Join-Path $PSScriptRoot '../artifacts/interactive-grad'
[void][IO.Directory]::CreateDirectory($root)
if ($Scenario -eq 'Graduate') {
    [void][IO.Directory]::CreateDirectory($gradRoot)
}
foreach ($name in @('2026-01-01-redis-pool','2026-01-02-api-sandbox','2026-01-03-中文实验')) {
    [void][IO.Directory]::CreateDirectory((Join-Path $root $name))
}
$before = (Get-Location).Path
if ($Scenario -eq 'Create') { tri 'new-interactive-test' -Path $root }
elseif ($Scenario -eq 'Graduate') { tri -Path $root -Destination $gradRoot }
else { tri -Path $root }
$after = (Get-Location).Path
if ($Scenario -eq 'Cancel' -and $after -ne $before) { throw 'Cancel changed location.' }
if ($Scenario -eq 'Browse' -and (Split-Path -Leaf $after) -ne '2026-01-01-redis-pool') { throw 'Wrong selection.' }
if ($Scenario -eq 'Create' -and (Split-Path -Leaf $after) -notlike '*-new-interactive-test') { throw 'Creation failed.' }
if ($Scenario -eq 'Delete' -and (Test-Path -LiteralPath (Join-Path $root '2026-01-01-redis-pool'))) { throw 'Delete did not remove selected project.' }
if ($Scenario -eq 'MultiDelete' -and ((Test-Path -LiteralPath (Join-Path $root '2026-01-01-redis-pool')) -or (Test-Path -LiteralPath (Join-Path $root '2026-01-02-api-sandbox')))) { throw 'MultiDelete did not remove marked projects.' }
if ($Scenario -eq 'Rename' -and (-not (Test-Path -LiteralPath (Join-Path $root '2026-01-01-redis-renamed')))) { throw 'Rename did not rename selected project.' }
if ($Scenario -eq 'Graduate' -and ((Test-Path -LiteralPath (Join-Path $root '2026-01-01-redis-pool')) -or (-not (Test-Path -LiteralPath (Join-Path $gradRoot 'redis-pool'))))) { throw 'Graduate did not move selected project.' }
Write-Host "INTERACTIVE PASS: $Scenario; location=$after"
