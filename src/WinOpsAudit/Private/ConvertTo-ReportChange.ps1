function ConvertTo-ReportChange {
    <#
    .SYNOPSIS
    Turns one difference into a WinOpsAudit.ReportChange object, the output of Compare-WinOpsAuditReport.

    .DESCRIPTION
    Private helper: makes an object in memory. The summary is the text a person reads first:
    - Changed: each property that changed, "Rights: Modify -> FullControl".
    - Added or removed: the finding's Detail when it has one; otherwise the columns its section
      shows in the HTML report, other than its key and its name ("Version: 2.47.1; Publisher: ...").
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [ValidateSet('Added', 'Removed', 'Changed')]
        [string] $Change,

        [Parameter(Mandatory)]
        [string] $Type,

        # The entry of the type in Data/Reports.psd1.
        [Parameter(Mandatory)]
        [hashtable] $Rule,

        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string] $Key,

        # The item from Read-ReportFile: Flat and Object. The newer one, or the older if removed.
        [Parameter(Mandatory)]
        [pscustomobject] $Item,

        [pscustomobject[]] $Difference = @()
    )

    $show = {
        param($value)
        if ($null -eq $value) { '(none)' } elseif ($value -eq '') { '(empty)' } else { $value }
    }
    $summary = if ($Change -eq 'Changed') {
        ($Difference | ForEach-Object { "$($_.Property): $(& $show $_.Before) -> $(& $show $_.After)" }) -join '; '
    } elseif ($Item.Flat.Contains('Detail') -and $Item.Flat['Detail']) {
        $Item.Flat['Detail']
    } else {
        ($Rule.Columns | Where-Object { $_ -notin $Rule.Key -and $_ -ne $Rule.Name -and $Item.Flat.Contains($_) -and $null -ne $Item.Flat[$_] -and $Item.Flat[$_] -ne '' } |
            ForEach-Object { "${_}: $($Item.Flat[$_])" }) -join '; '
    }

    [pscustomobject]@{
        PSTypeName          = 'WinOpsAudit.ReportChange'
        Change              = $Change
        Type                = $Type
        Section             = $Rule.Title
        Key                 = $Key
        Name                = if ($Item.Flat.Contains($Rule.Name)) { $Item.Flat[$Rule.Name] }
        Rule                = $Item.Flat['Rule']
        Severity            = $Item.Flat['Severity']
        Summary             = $summary
        Changes             = @($Difference)
        Item                = $Item.Object
        ReferenceCreatedAt  = $null
        DifferenceCreatedAt = $null
    }
}
