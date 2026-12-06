function ConvertFrom-FileTime {
    <#
    .SYNOPSIS
    Turns a date as Active Directory stores it in lastLogonTimestamp or pwdLastSet into a UTC
    DateTime, or $null for "never".

    .DESCRIPTION
    Private helper. Those attributes hold a FILETIME, written as text: the number of
    100-nanosecond intervals since 1601-01-01, in UTC. So 116444736000000000 is
    1970-01-01 00:00:00 UTC.

    Two values mean "never" rather than a date: 0, and the largest number a 64-bit integer holds
    (9223372036854775807, used by accountExpires). Both give $null, and so does an empty value or
    anything that is not a number: an unknown date is not guessed.
    #>
    [CmdletBinding()]
    [OutputType([datetime])]
    param(
        [Parameter(Position = 0)]
        [AllowNull()]
        [AllowEmptyString()]
        [string] $Value
    )

    $ticks = 0L
    $integer = [System.Globalization.NumberStyles]::Integer
    $invariant = [cultureinfo]::InvariantCulture
    if (-not [long]::TryParse("$Value".Trim(), $integer, $invariant, [ref] $ticks)) {
        return $null
    }
    if ($ticks -le 0 -or $ticks -eq [long]::MaxValue) {
        return $null
    }
    try {
        [datetime]::FromFileTimeUtc($ticks)
    } catch [System.ArgumentOutOfRangeException] {
        # After the year 9999: not a date anyone set.
        $null
    }
}
