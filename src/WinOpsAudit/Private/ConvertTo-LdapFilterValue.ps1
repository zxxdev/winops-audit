function ConvertTo-LdapFilterValue {
    <#
    .SYNOPSIS
    Writes a value so that it can go inside an LDAP filter: a text, or a SID as its bytes.

    .DESCRIPTION
    Private helper. In a filter such as (memberOf=<value>), five characters mean something to
    LDAP: \ * ( ) and the null character. Inside a value they are written as a backslash and two
    hex digits (RFC 4515): a group named "Sales (EMEA)" becomes Sales \28EMEA\29. Distinguished
    names often hold a backslash (CN=Smith\, John), so every DN put in a filter goes through here.

    -Sid writes a SID as its bytes, each as \xx: (objectSid=\01\02\00...). That is the form every
    directory accepts for a binary attribute.
    #>
    [CmdletBinding(DefaultParameterSetName = 'Text')]
    [OutputType([string])]
    param(
        [Parameter(Mandatory, ParameterSetName = 'Text')]
        [AllowEmptyString()]
        [string] $Text,

        [Parameter(Mandatory, ParameterSetName = 'Sid')]
        [ValidatePattern('^S-1-\d+(-\d+)*$')]
        [string] $Sid
    )

    if ($PSCmdlet.ParameterSetName -eq 'Text') {
        $escaped = [System.Text.StringBuilder]::new()
        foreach ($character in $Text.ToCharArray()) {
            if ($character -in '\', '*', '(', ')', [char]0) {
                $null = $escaped.Append('\{0:x2}' -f [int]$character)
            } else {
                $null = $escaped.Append($character)
            }
        }
        return $escaped.ToString()
    }

    # The layout of ConvertFrom-BinarySid, the other way round.
    $parts = $Sid.Split('-')
    $authority = [long]$parts[2]
    $subAuthorities = @($parts | Select-Object -Skip 3)
    if ($authority -ge [math]::Pow(2, 48) -or $subAuthorities.Count -gt 15) {
        throw [System.ArgumentException]::new("'$Sid' is not a valid SID.")
    }
    $bytes = [System.Collections.Generic.List[byte]]::new()
    $bytes.Add([byte]$parts[1])
    $bytes.Add([byte]$subAuthorities.Count)
    foreach ($shift in 40, 32, 24, 16, 8, 0) {
        $bytes.Add([byte](($authority -shr $shift) -band 0xFF))
    }
    foreach ($digits in $subAuthorities) {
        $part = [long]$digits
        if ($part -gt [uint32]::MaxValue) {
            throw [System.ArgumentException]::new("'$Sid' is not a valid SID: $part does not fit in 32 bits.")
        }
        foreach ($shift in 0, 8, 16, 24) {
            $bytes.Add([byte](($part -shr $shift) -band 0xFF))
        }
    }
    -join ($bytes | ForEach-Object { '\{0:x2}' -f $_ })
}
