function ConvertFrom-BinarySid {
    <#
    .SYNOPSIS
    Turns a SID as the directory stores it (bytes) into its text form, S-1-5-21-....

    .DESCRIPTION
    Private helper. LDAP returns objectSid as bytes. Their layout:

      byte 0      revision, always 1
      byte 1      how many sub-authorities follow
      bytes 2-7   the identifier authority, a 48-bit number, most significant byte first
      then        each sub-authority, a 32-bit number, least significant byte first

    So 01 02 00 00 00 00 00 05 20 00 00 00 20 02 00 00 is S-1-5-32-544, BUILTIN\Administrators.
    Written out by hand instead of with .NET's SecurityIdentifier, which belongs to the Windows
    part of .NET: this runs the same on Linux.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [byte[]] $Bytes
    )

    if ($Bytes.Length -lt 8 -or $Bytes.Length -ne 8 + 4 * $Bytes[1]) {
        throw [System.ArgumentException]::new("$($Bytes.Length) bytes are not a SID: a SID is 8 bytes plus 4 for each sub-authority.")
    }
    $authority = 0L
    foreach ($index in 2..7) {
        $authority = $authority * 256 + $Bytes[$index]
    }
    $text = [System.Text.StringBuilder]::new("S-$($Bytes[0])-$authority")
    for ($offset = 8; $offset -lt $Bytes.Length; $offset += 4) {
        # Long arithmetic, not shifts: a shift on a 32-bit number would turn the top bit into a sign.
        $part = [long]$Bytes[$offset] + 256L * $Bytes[$offset + 1] + 65536L * $Bytes[$offset + 2] + 16777216L * $Bytes[$offset + 3]
        $null = $text.Append("-$part")
    }
    $text.ToString()
}
