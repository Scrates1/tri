Set-StrictMode -Version 2.0
$script:ModuleRoot = $PSScriptRoot
foreach ($file in @('Storage.ps1', 'Projects.ps1', 'Git.ps1', 'Commands.ps1')) {
    . (Join-Path $PSScriptRoot "Private/$file")
}

Register-ArgumentCompleter -CommandName tri -ParameterName Words -ScriptBlock {
    param($commandName, $parameterName, $wordToComplete, $commandAst, $fakeBoundParameters)
    try {
        $subcommands = @('new', 'cd', 'list', 'rename', 'mv', 'delete', 'rm', 'graduate', 'grad', 'migrate', 'clone', 'worktree', 'root', 'help', 'version')
        $projectCommands = @('cd', 'delete', 'rm', 'rename', 'mv', 'graduate', 'grad')
        $valueParams = @('Path', 'Destination')

        $positional = New-Object 'System.Collections.Generic.List[string]'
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
                if ($el -is [System.Management.Automation.Language.StringConstantExpressionAst]) {
                    $positional.Add($el.Value)
                } else {
                    $positional.Add($el.Extent.Text.Trim("'", '"'))
                }
            }
        }

        $needle = if ($null -ne $wordToComplete) { $wordToComplete.Trim("'", '"') } else { '' }
        $argIndex = if ([string]::IsNullOrEmpty($wordToComplete)) { $positional.Count } else { [math]::Max(0, $positional.Count - 1) }

        $completeSubcommands = ($argIndex -eq 0)
        $completeProjects = $false
        if ($argIndex -eq 0) {
            $completeProjects = $true
        } elseif ($argIndex -eq 1 -and $positional.Count -ge 1) {
            foreach ($pc in $projectCommands) {
                if ([string]::Equals($positional[0], $pc, [StringComparison]::OrdinalIgnoreCase)) {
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
                $prefixMatches = New-Object 'System.Collections.Generic.List[object]'
                $substringMatches = New-Object 'System.Collections.Generic.List[object]'
                foreach ($dirPath in [IO.Directory]::EnumerateDirectories($root)) {
                    $dirName = [IO.Path]::GetFileName($dirPath)
                    if ([string]::IsNullOrEmpty($dirName)) { continue }
                    if ($dirName.StartsWith('.', [StringComparison]::Ordinal)) { continue }
                    $slug = $dirName -replace '^\d{4}-\d{2}-\d{2}-', ''
                    if ([string]::IsNullOrEmpty($needle) -or
                        $dirName.StartsWith($needle, [StringComparison]::OrdinalIgnoreCase) -or
                        $slug.StartsWith($needle, [StringComparison]::OrdinalIgnoreCase)) {
                        $prefixMatches.Add(@{ Name = $dirName; FullPath = $dirPath })
                    } elseif ($dirName.IndexOf($needle, [StringComparison]::OrdinalIgnoreCase) -ge 0) {
                        $substringMatches.Add(@{ Name = $dirName; FullPath = $dirPath })
                    }
                }
                $ordered = @($prefixMatches | Sort-Object { $_.Name } -Descending) + @($substringMatches | Sort-Object { $_.Name } -Descending)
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
