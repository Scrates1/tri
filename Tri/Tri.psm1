Set-StrictMode -Version 2.0
$script:ModuleRoot = $PSScriptRoot
foreach ($file in @('Storage.ps1', 'Projects.ps1', 'Git.ps1', 'Commands.ps1')) {
    . (Join-Path $PSScriptRoot "Private/$file")
}
Export-ModuleMember -Function tri, Get-TriProject, New-TriProject, Enter-TriProject, Remove-TriProject, Rename-TriProject, Move-TriProject, Import-TriProject
