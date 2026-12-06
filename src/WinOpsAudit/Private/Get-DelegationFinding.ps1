function Get-DelegationFinding {
    <#
    .SYNOPSIS
    Judges accounts for rule AD-004: trusted for unconstrained delegation.

    .DESCRIPTION
    Private helper. Reads nothing from the directory, like the other rules.

    With unconstrained delegation (the TrustedForDelegation flag of userAccountControl), whoever
    connects to that computer or service leaves it a Kerberos ticket it can use to act as them
    anywhere in the domain. If it is taken over while an administrator is connected, the domain
    goes with it.

    Domain controllers have it by design and are left out: they carry the ServerTrustAccount
    flag. Computer and user accounts are both judged. Disabled accounts are left out unless
    -IncludeDisabled.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        # Entries with sAMAccountName, objectSid, objectClass and userAccountControl.
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [pscustomobject[]] $Account,

        [switch] $IncludeDisabled
    )

    $flags = (Get-DirectoryData).AccountFlags

    foreach ($entry in $Account) {
        $info = ConvertFrom-DirectoryEntry -Entry $entry
        if (-not $info.Enabled -and -not $IncludeDisabled) {
            continue
        }
        if (-not ($info.Flags -band $flags.TrustedForDelegation) -or ($info.Flags -band $flags.ServerTrustAccount)) {
            continue
        }

        [pscustomobject]@{
            Rule     = 'AD-004'
            Account  = $info
            Evidence = [pscustomobject]@{
                Delegation         = 'Unconstrained'
                UserAccountControl = $info.Flags
            }
            Detail   = 'Trusted for unconstrained delegation: it keeps the Kerberos ticket of whoever connects to it and can act as them anywhere. Whoever takes it over can act as any account that connects, a domain admin included.'
        }
    }
}
