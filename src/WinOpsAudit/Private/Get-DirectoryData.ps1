function Get-DirectoryData {
    <#
    .SYNOPSIS
    Reads the numbers the Active Directory rules use (Data/ActiveDirectory.psd1).

    .DESCRIPTION
    Private helper: not exported. The file is read once per session and kept: the rules ask
    for it for every entry they judge.
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param()

    # Get-Variable and not $script:directoryData: reading a variable that was never set is an
    # error in strict mode.
    $kept = Get-Variable -Name directoryData -Scope Script -ValueOnly -ErrorAction Ignore
    if (-not $kept) {
        $path = Join-Path -Path $PSScriptRoot -ChildPath '../Data/ActiveDirectory.psd1'
        $kept = Import-PowerShellDataFile -LiteralPath $path
        $script:directoryData = $kept
    }
    $kept
}
