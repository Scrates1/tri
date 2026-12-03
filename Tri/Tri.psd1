@{
    RootModule = 'Tri.psm1'
    ModuleVersion = '1.3.1'
    GUID = '532cb13f-16c1-4602-9e9b-a28a2027860d'
    Author = 'Scrates1'
    Description = 'Native PowerShell experiment directories, inspired by tobi/try.'
    PowerShellVersion = '5.1'
    FunctionsToExport = @('tri', 'Get-TriProject', 'New-TriProject', 'Enter-TriProject', 'Remove-TriProject', 'Rename-TriProject', 'Move-TriProject', 'Import-TriProject')
    CmdletsToExport = @()
    VariablesToExport = @()
    AliasesToExport = @()
    PrivateData = @{ PSData = @{ Tags = @('Windows', 'PowerShell', 'workspace'); LicenseUri = 'https://opensource.org/license/mit'; ProjectUri = 'https://github.com/Scrates1/tri' } }
}
