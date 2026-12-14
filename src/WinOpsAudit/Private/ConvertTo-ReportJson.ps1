function ConvertTo-ReportJson {
    <#
    .SYNOPSIS
    Writes the report as JSON text: every property of every object, grouped by kind.

    .DESCRIPTION
    Private helper: builds the text and writes no file. This is the file to keep, and the one
    Compare-WinOpsAuditReport reads, so it says what it is and which version of the format:

        {
          "format": "WinOpsAudit.Report",
          "version": 1,
          "title": "...",
          "createdAt": "2026-12-14T09:30:00.0000000Z",
          "module": "0.1.0",
          "sections": [ { "type": "WinOpsAudit.Certificate", "count": 2, "items": [ ... ] } ]
        }

    Values go through ConvertTo-ReportValue: dates in UTC, nested evidence kept.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        # Sections from Group-ReportObject: Type, Title and Items.
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]] $Section,

        [Parameter(Mandatory)]
        [string] $Title,

        [Parameter(Mandatory)]
        [datetime] $CreatedAt,

        [Parameter(Mandatory)]
        [string] $ModuleVersion
    )

    $sections = foreach ($part in $Section) {
        $items = [System.Collections.Generic.List[object]]::new()
        foreach ($item in $part.Items) {
            $items.Add((ConvertTo-ReportValue -Value $item))
        }
        [ordered]@{
            type  = $part.Type
            count = $items.Count
            items = $items.ToArray()
        }
    }
    $document = [ordered]@{
        format    = 'WinOpsAudit.Report'
        version   = 1
        title     = $Title
        createdAt = ConvertTo-ReportValue -Value $CreatedAt
        module    = $ModuleVersion
        sections  = @($sections)
    }
    # Deep enough for any evidence the module writes; ConvertTo-Json cuts deeper levels to text.
    ConvertTo-Json -InputObject $document -Depth 20
}
