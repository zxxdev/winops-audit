@{
    # The tools the build uses, each pinned to an exact version from the PowerShell Gallery.
    # Before raising one: check it is the official package and that the version is at least
    # 7 days old (see CONTRIBUTING.md).
    'Pester'                                = '6.2.0'
    'PSScriptAnalyzer'                      = '1.25.0'
    'Microsoft.PowerShell.PlatyPS'          = '1.0.3'
    # Only for RemoteUp and the tests tagged Remote: the module itself does not need them.
    'Microsoft.PowerShell.SecretManagement' = '1.1.2'
    'Microsoft.PowerShell.SecretStore'      = '1.0.6'
}
