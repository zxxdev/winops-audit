function Format-DayCount {
    <#
    .SYNOPSIS
    Writes a number of days as text: "1 day", "400 days".

    .DESCRIPTION
    Private helper for the Detail of the findings, so that none of them says "1 days".
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory, Position = 0)]
        [int] $Days
    )

    if ($Days -eq 1) { '1 day' } else { "$Days days" }
}
