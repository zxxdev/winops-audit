function Get-ReportData {
    <#
    .SYNOPSIS
    Reads how the report layer handles each kind of object (Data/Reports.psd1).

    .DESCRIPTION
    Private helper: not exported. Returns a hashtable keyed by type name (WinOpsAudit.Certificate),
    each with Title, Name, Key, Ignore and Columns, and for findings Changes (the colour of each change). With -Labels,
    returns instead the column headings of the HTML report, by property name.
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [switch] $Labels
    )

    $path = Join-Path -Path $PSScriptRoot -ChildPath '../Data/Reports.psd1'
    $data = Import-PowerShellDataFile -LiteralPath $path
    if ($Labels) { $data.Labels } else { $data.Types }
}
