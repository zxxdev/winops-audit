function ConvertTo-ReportCsv {
    <#
    .SYNOPSIS
    Writes one section of a report as CSV text: a row per object, a column per property.

    .DESCRIPTION
    Private helper: builds the text and writes no file. A CSV file has one header row, so it
    holds one kind of object; the caller refuses a mix before getting here.

    Each cell is one value, so nothing reads as System.Object[]:
    - Dates in UTC, as in the JSON report.
    - A list of plain values joined with "; " (the names of a certificate).
    - Anything nested (Evidence, a list of objects) as compact JSON.
    - A cell that starts with =, +, -, @, a tab or a carriage return and is not a number gets a
      leading apostrophe. A spreadsheet would run it as a formula, and the text comes from the
      audited systems: an account name can be made to look like one.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        # One section from Group-ReportObject.
        [Parameter(Mandatory)]
        [pscustomobject] $Section
    )

    $rows = foreach ($item in $Section.Items) {
        $values = ConvertTo-ReportValue -Value $item
        $row = [ordered]@{}
        foreach ($name in $values.Keys) {
            $row[$name] = ConvertTo-CsvCell -Value $values[$name]
        }
        [pscustomobject]$row
    }
    # Every field in quotes, a header row, and no #TYPE line (PowerShell 7 writes none).
    ($rows | ConvertTo-Csv -UseQuotes Always) -join "`r`n"
}
