function Get-PasswordNeverExpiresFinding {
    <#
    .SYNOPSIS
    Judges user accounts for rule AD-002: a password set never to expire on a person's account.

    .DESCRIPTION
    Private helper. Reads nothing from the directory, like the other rules.

    "Password never expires" is the DontExpirePassword flag of userAccountControl. It is usual on
    a service account, whose password is changed by hand on a plan; on a person's account it means
    the same password for years. The directory does not say whether an account belongs to a
    person or to a service, and the rule does not guess from the name. It uses the one sign
    the directory has: a service principal name (SPN), which Kerberos needs to reach a service and
    a person's account does not have. So:

    - The flag, and no SPN: a finding. The account may still be a service's; the finding says
      why it was taken for a person's, and the reader decides.
    - The flag and an SPN: taken for a service account, not reported.
    - Disabled accounts are left out unless -IncludeDisabled; Guest and krbtgt never count.
    - Only user accounts: a computer account is left out even if one is passed in.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        # Entries with sAMAccountName, objectSid, userAccountControl, servicePrincipalName and pwdLastSet.
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [pscustomobject[]] $Account,

        [Parameter(Mandatory)]
        [datetime] $Now,

        [switch] $IncludeDisabled
    )

    $data = Get-DirectoryData
    $neverExpires = $data.AccountFlags.DontExpirePassword
    $nowUtc = $Now.ToUniversalTime()

    foreach ($entry in $Account) {
        $info = ConvertFrom-DirectoryEntry -Entry $entry
        if ($info.ObjectClass -ne 'User' -or (-not $info.Enabled -and -not $IncludeDisabled) -or $info.Rid -in $data.BuiltInAccountRids) {
            continue
        }
        if (-not ($info.Flags -band $neverExpires) -or @($entry.servicePrincipalName).Count -gt 0) {
            continue
        }
        # pwdLastSet is 0 when the password must be changed at the next sign-in.
        $passwordLastSet = ConvertFrom-FileTime @($entry.pwdLastSet)[0]
        $age = if ($passwordLastSet) { [int][math]::Floor(($nowUtc - $passwordLastSet).TotalDays) }
        $ago = if ($age -eq 0) { 'today' } else { "$(Format-DayCount $age) ago" }
        $when = if ($passwordLastSet) { " It was last set $ago, on $($passwordLastSet.ToString('yyyy-MM-dd'))." } else { '' }

        [pscustomobject]@{
            Rule     = 'AD-002'
            Account  = $info
            Evidence = [pscustomobject]@{
                UserAccountControl      = $info.Flags
                HasServicePrincipalName = $false
                PasswordLastSet         = $passwordLastSet
                PasswordAgeDays         = $age
            }
            Detail   = "The password never expires, and the account has no service principal name, so it is taken for a person's.$when"
        }
    }
}
