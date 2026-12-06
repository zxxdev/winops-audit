function ConvertFrom-GeneralizedTime {
    <#
    .SYNOPSIS
    Turns a date as LDAP writes it in whenCreated (20261206113432.0Z) into a UTC DateTime, or $null.

    .DESCRIPTION
    Private helper. whenCreated and whenChanged use the GeneralizedTime syntax of LDAP: year,
    month, day, hours, minutes and seconds, an optional fraction, and Z for UTC. Anything else
    gives $null: an unknown date is not guessed.
    #>
    [CmdletBinding()]
    [OutputType([datetime])]
    param(
        [Parameter(Position = 0)]
        [AllowNull()]
        [AllowEmptyString()]
        [string] $Value
    )

    $date = [datetime]::MinValue
    $formats = [string[]]@('yyyyMMddHHmmss.FFFFFFF\Z', 'yyyyMMddHHmmss\Z')
    $styles = [System.Globalization.DateTimeStyles]::AssumeUniversal -bor [System.Globalization.DateTimeStyles]::AdjustToUniversal
    if ([datetime]::TryParseExact("$Value".Trim(), $formats, [cultureinfo]::InvariantCulture, $styles, [ref] $date)) {
        return $date
    }
    $null
}
