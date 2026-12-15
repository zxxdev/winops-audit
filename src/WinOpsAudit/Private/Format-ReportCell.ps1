function Format-ReportCell {
    <#
    .SYNOPSIS
    Turns one property value into the short text a cell of the HTML report shows.

    .DESCRIPTION
    Private helper. Gives text, not HTML: the caller encodes it.
    - Dates in UTC, to the minute (2026-12-14 09:30): the page says its times are UTC.
    - True and false as Yes and No.
    - A list of plain values joined with ", ".
    - An object as "Name: value" pairs joined with "; ", one level deep.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [AllowNull()]
        [AllowEmptyString()]
        [object] $Value
    )

    if ($null -eq $Value) {
        return ''
    }
    if ($Value -is [string]) {
        return $Value
    }
    if ($Value -is [datetime]) {
        return $Value.ToUniversalTime().ToString('yyyy-MM-dd HH:mm', [cultureinfo]::InvariantCulture)
    }
    if ($Value -is [datetimeoffset]) {
        return $Value.UtcDateTime.ToString('yyyy-MM-dd HH:mm', [cultureinfo]::InvariantCulture)
    }
    if ($Value -is [bool]) {
        return $(if ($Value) { 'Yes' } else { 'No' })
    }
    if ($Value -is [System.Collections.IDictionary]) {
        return ($Value.Keys | ForEach-Object { "${_}: $(Format-ReportCell -Value $Value[$_])" }) -join '; '
    }
    if ($Value -is [System.Management.Automation.PSCustomObject]) {
        return ($Value.PSObject.Properties | ForEach-Object { "$($_.Name): $(Format-ReportCell -Value $_.Value)" }) -join '; '
    }
    if ($Value -is [System.Collections.IEnumerable]) {
        return (@($Value) | ForEach-Object { Format-ReportCell -Value $_ }) -join ', '
    }
    [System.Convert]::ToString($Value, [cultureinfo]::InvariantCulture)
}
