function ConvertTo-Sid {
    <#
    .SYNOPSIS
    Turns an account name (CONTOSO\Domain Admins) or a SID written as text into a SID.

    .DESCRIPTION
    Private helper. A SID is kept as it is; a name is translated by Windows. Names depend on the
    language of Windows (BUILTIN\Administrators is BUILTIN\Administradores in Spanish), so the
    module compares SIDs and only uses names for what a person types. Fails if Windows does not
    know the name.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [string] $Identity
    )

    if ($Identity -match '^S-1(-\d+)+$') {
        return $Identity.ToUpperInvariant()
    }
    $account = [System.Security.Principal.NTAccount]::new($Identity)
    $account.Translate([System.Security.Principal.SecurityIdentifier]).Value
}
