@{
    RootModule = 'TryWindows.psm1'
    ModuleVersion = '1.2.0'
    GUID = '532cb13f-16c1-4602-9e9b-a28a2027860d'
    Author = 'Scrates1'
    Description = 'Native PowerShell experiment directories, inspired by tobi/try.'
    PowerShellVersion = '5.1'
    FunctionsToExport = @('tri', 'Get-TryProject', 'New-TryProject', 'Enter-TryProject', 'Remove-TryProject', 'Rename-TryProject', 'Move-TryProject', 'Import-TryProject')
    CmdletsToExport = @()
    VariablesToExport = @()
    AliasesToExport = @()
    PrivateData = @{ PSData = @{ Tags = @('Windows', 'PowerShell', 'workspace'); LicenseUri = 'https://opensource.org/license/mit'; ProjectUri = 'https://github.com/Scrates1/try-windows' } }
}
