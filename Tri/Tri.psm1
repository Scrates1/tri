Set-StrictMode -Version 2.0
$script:ModuleRoot = $PSScriptRoot
foreach ($file in @('EngineCache.ps1', 'Storage.ps1', 'Git.ps1', 'Projects.ps1', 'Commands.ps1')) {
    . (Join-Path $PSScriptRoot "Private/$file")
}

Register-ArgumentCompleter -CommandName tri -ParameterName Words -ScriptBlock {
    param($commandName, $parameterName, $wordToComplete, $commandAst, $fakeBoundParameters)
    try {
        $subcommands = @('new', 'cd', 'list', 'rename', 'mv', 'delete', 'rm', 'graduate', 'grad', 'migrate', 'clone', 'worktree', 'root', 'help', 'version')
        $projectCommands = @('cd', 'delete', 'rm', 'rename', 'mv', 'graduate', 'grad')
        $valueParams = @('Path', 'Destination')

        $positional = New-Object 'System.Collections.Generic.List[object]'
        if ($null -ne $commandAst -and $null -ne $commandAst.CommandElements) {
            $elements = $commandAst.CommandElements
            for ($i = 1; $i -lt $elements.Count; $i++) {
                $el = $elements[$i]
                if ($el -is [System.Management.Automation.Language.CommandParameterAst]) {
                    $pName = $el.ParameterName
                    if ($null -eq $el.Argument -and -not [string]::IsNullOrEmpty($pName)) {
                        $takesValue = $false
                        foreach ($vp in $valueParams) {
                            if ($vp.StartsWith($pName, [StringComparison]::OrdinalIgnoreCase)) {
                                $takesValue = $true
                                break
                            }
                        }
                        if ($takesValue) { $i++ }
                    }
                    continue
                }
                $rawText = $el.Extent.Text
                $valText = if ($el -is [System.Management.Automation.Language.StringConstantExpressionAst]) {
                    $el.Value
                } else {
                    $rawText.Trim("'", '"')
                }
                $positional.Add(@{ Raw = $rawText; Value = $valText })
            }
        }

        $needle = if ($null -ne $wordToComplete) { $wordToComplete.Trim("'", '"') } else { '' }
        if ([string]::IsNullOrEmpty($wordToComplete)) {
            $argIndex = $positional.Count
        } else {
            $argIndex = [math]::Max(0, $positional.Count - 1)
            for ($i = $positional.Count - 1; $i -ge 0; $i--) {
                if ([string]::Equals($positional[$i].Raw, $wordToComplete, [StringComparison]::Ordinal) -or
                    [string]::Equals($positional[$i].Value, $needle, [StringComparison]::Ordinal)) {
                    $argIndex = $i
                    break
                }
            }
        }

        $subcmd = if ($positional.Count -ge 1) { $positional[0].Value } else { '' }
        $completeFilesystem = $false
        if ($argIndex -eq 0 -and -not [string]::IsNullOrEmpty($needle) -and $needle -match '^(\.|~|\\|/|[A-Za-z]:)') {
            $completeFilesystem = $true
        } elseif ($argIndex -eq 1 -and ($subcmd -eq 'migrate' -or $subcmd -eq 'worktree')) {
            $completeFilesystem = $true
        } elseif ($argIndex -eq 2 -and ($subcmd -eq 'graduate' -or $subcmd -eq 'grad')) {
            $completeFilesystem = $true
        }

        if ($completeFilesystem) {
            foreach ($fsResult in [System.Management.Automation.CompletionCompleters]::CompleteFilename($wordToComplete)) {
                $fsResult
            }
            return
        }

        $completeSubcommands = ($argIndex -eq 0)
        $completeProjects = $false
        if ($argIndex -eq 0) {
            $completeProjects = $true
        } elseif ($argIndex -eq 1 -and $positional.Count -ge 1) {
            foreach ($pc in $projectCommands) {
                if ([string]::Equals($subcmd, $pc, [StringComparison]::OrdinalIgnoreCase)) {
                    $completeProjects = $true
                    break
                }
            }
        }

        if ($completeSubcommands) {
            foreach ($cmd in $subcommands) {
                if ([string]::IsNullOrEmpty($needle) -or $cmd.StartsWith($needle, [StringComparison]::OrdinalIgnoreCase)) {
                    New-Object System.Management.Automation.CompletionResult($cmd, $cmd, 'ParameterValue', "tri $cmd")
                }
            }
        }

        if ($completeProjects) {
            $pathOverride = ''
            if ($null -ne $fakeBoundParameters -and $fakeBoundParameters.ContainsKey('Path')) {
                $pathOverride = [string]$fakeBoundParameters['Path']
            }
            $root = Get-TriRoot $pathOverride
            if ([IO.Directory]::Exists($root)) {
                $visitTicks = @{}
                $stateFile = Join-Path $root '.tri.json'
                if ([IO.File]::Exists($stateFile)) {
                    try {
                        $rawState = [IO.File]::ReadAllText($stateFile) | ConvertFrom-Json -ErrorAction Stop
                        if ($null -ne $rawState -and $null -ne $rawState.PSObject.Properties['Visits'] -and $null -ne $rawState.Visits) {
                            foreach ($prop in $rawState.Visits.PSObject.Properties) {
                                try {
                                    if ($prop.Value -is [datetime]) {
                                        $dt = if ($prop.Value.Kind -eq [DateTimeKind]::Unspecified) {
                                            [datetime]::SpecifyKind($prop.Value, [DateTimeKind]::Utc)
                                        } else {
                                            $prop.Value.ToUniversalTime()
                                        }
                                        $visitTicks[$prop.Name] = $dt.Ticks
                                    } else {
                                        $dt = [datetime]::Parse(
                                            [string]$prop.Value,
                                            [Globalization.CultureInfo]::InvariantCulture,
                                            ([Globalization.DateTimeStyles]::AssumeUniversal -bor [Globalization.DateTimeStyles]::AdjustToUniversal)
                                        )
                                        $visitTicks[$prop.Name] = $dt.Ticks
                                    }
                                } catch {}
                            }
                        }
                    } catch {}
                }

                $prefixMatches = New-Object 'System.Collections.Generic.List[object]'
                $substringMatches = New-Object 'System.Collections.Generic.List[object]'
                foreach ($dirPath in [IO.Directory]::EnumerateDirectories($root)) {
                    $dirName = [IO.Path]::GetFileName($dirPath)
                    if ([string]::IsNullOrEmpty($dirName)) { continue }
                    if ($dirName.StartsWith('.', [StringComparison]::Ordinal)) { continue }
                    $slug = $dirName -replace '^\d{4}-\d{2}-\d{2}-', ''
                    $ticks = if ($visitTicks.ContainsKey($dirName)) { $visitTicks[$dirName] } else { [long]0 }
                    if ([string]::IsNullOrEmpty($needle) -or
                        $dirName.StartsWith($needle, [StringComparison]::OrdinalIgnoreCase) -or
                        $slug.StartsWith($needle, [StringComparison]::OrdinalIgnoreCase)) {
                        $prefixMatches.Add(@{ Name = $dirName; FullPath = $dirPath; Ticks = $ticks })
                    } elseif ($dirName.IndexOf($needle, [StringComparison]::OrdinalIgnoreCase) -ge 0) {
                        $substringMatches.Add(@{ Name = $dirName; FullPath = $dirPath; Ticks = $ticks })
                    }
                }
                $sortProps = @(
                    @{ Expression = { $_.Ticks }; Descending = $true },
                    @{ Expression = { $_.Name }; Descending = $true }
                )
                $ordered = @($prefixMatches | Sort-Object -Property $sortProps) + @($substringMatches | Sort-Object -Property $sortProps)
                foreach ($entry in $ordered) {
                    $name = $entry.Name
                    $completionText = if ($name.StartsWith('-', [StringComparison]::Ordinal) -or $name -match '[\s''"`$;&|<>()\[\]{},#@]') {
                        "'" + $name.Replace("'", "''") + "'"
                    } else {
                        $name
                    }
                    New-Object System.Management.Automation.CompletionResult($completionText, $name, 'ParameterValue', $entry.FullPath)
                }
            }
        }
    } catch {
        # Never break interactive tab completion on transient filesystem errors.
    }
}

Export-ModuleMember -Function tri, Get-TriProject, New-TriProject, Enter-TriProject, Remove-TriProject, Rename-TriProject, Move-TriProject, Import-TriProject
