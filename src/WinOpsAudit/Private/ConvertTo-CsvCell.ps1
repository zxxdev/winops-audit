function ConvertTo-CsvCell {
    <#
    .SYNOPSIS
    Turns one value, already converted by ConvertTo-ReportValue, into the text of a CSV cell.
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
    $text = if ($Value -is [System.Collections.IDictionary]) {
        ConvertTo-Json -InputObject $Value -Depth 20 -Compress
    } elseif ($Value -is [array]) {
        $nested = @($Value | Where-Object { $_ -is [System.Collections.IDictionary] -or $_ -is [array] })
        if ($nested.Count -gt 0) {
            ConvertTo-Json -InputObject $Value -Depth 20 -Compress
        } else {
            ($Value | ForEach-Object { [string]$_ }) -join '; '
        }
    } elseif ($Value -is [bool]) {
        if ($Value) { 'True' } else { 'False' }
    } elseif ($Value -is [string]) {
        $Value
    } else {
        # Numbers in the invariant culture: 2.5, not 2,5, whatever the computer's language.
        [System.Convert]::ToString($Value, [cultureinfo]::InvariantCulture)
    }

    $number = 0.0
    $isNumber = [double]::TryParse($text, [System.Globalization.NumberStyles]::Float, [cultureinfo]::InvariantCulture, [ref] $number)
    if ($text -match '^[=+\-@\t\r]' -and -not $isNumber) {
        $text = "'" + $text
    }
    $text
}
