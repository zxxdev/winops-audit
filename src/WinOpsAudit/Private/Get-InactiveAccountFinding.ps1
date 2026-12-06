function Get-InactiveAccountFinding {
    <#
    .SYNOPSIS
    Judges user accounts for rule AD-001: not used for a long time.

    .DESCRIPTION
    Private helper. Reads nothing from the directory: it gets the entries and the time, and
    returns one raw finding per account, so every case is tested with prepared entries.

    The last sign-in is lastLogonTimestamp, not lastLogon. lastLogon is exact but kept by each
    domain controller on its own, never replicated: reading it means asking every controller.
    lastLogonTimestamp is replicated, and the controller only writes it again when the stored
    value is older than msDS-LogonTimeSyncInterval (14 days, minus a random part), so it can be
    up to 14 days behind. For "not used in 90 days" that does not matter.

    - Used, but not since the threshold: a finding.
    - Never used (no lastLogonTimestamp, or 0): a finding only if the account was created before
      the threshold, so that an account made yesterday is not reported. If its creation date
      cannot be read, it is reported: an audit should not stay quiet about what it cannot tell.
    - Disabled accounts are left out unless -IncludeDisabled: they cannot sign in.
    - Guest and krbtgt are never reported, found by their relative identifier, not by name.
    - Only user accounts: a computer account is left out even if one is passed in.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        # Entries with sAMAccountName, objectSid, userAccountControl, lastLogonTimestamp and whenCreated.
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [pscustomobject[]] $Account,

        [Parameter(Mandatory)]
        [datetime] $Now,

        [Parameter(Mandatory)]
        [ValidateRange(1, 36500)]
        [int] $InactiveDays,

        [switch] $IncludeDisabled
    )

    $builtIn = (Get-DirectoryData).BuiltInAccountRids
    $nowUtc = $Now.ToUniversalTime()
    $cutoff = $nowUtc.AddDays(-$InactiveDays)

    foreach ($entry in $Account) {
        $info = ConvertFrom-DirectoryEntry -Entry $entry
        if ($info.ObjectClass -ne 'User' -or (-not $info.Enabled -and -not $IncludeDisabled) -or $info.Rid -in $builtIn) {
            continue
        }
        $lastLogon = ConvertFrom-FileTime @($entry.lastLogonTimestamp)[0]
        $created = ConvertFrom-GeneralizedTime @($entry.whenCreated)[0]

        if ($lastLogon) {
            if ($lastLogon -gt $cutoff) {
                continue
            }
            $days = [int][math]::Floor(($nowUtc - $lastLogon).TotalDays)
            $detail = "Not used for $(Format-DayCount $days): the last sign-in the domain recorded (lastLogonTimestamp) was on $($lastLogon.ToString('yyyy-MM-dd')), and that date can be up to 14 days behind."
        } else {
            if ($created -and $created -gt $cutoff) {
                continue
            }
            $days = if ($created) { [int][math]::Floor(($nowUtc - $created).TotalDays) }
            $detail = if ($created) {
                "Never signed in, and created $(Format-DayCount $days) ago, on $($created.ToString('yyyy-MM-dd'))."
            } else {
                'Never signed in, and when it was created cannot be read.'
            }
        }

        [pscustomobject]@{
            Rule     = 'AD-001'
            Account  = $info
            Evidence = [pscustomobject]@{
                NeverSignedIn      = -not $lastLogon
                LastLogonTimestamp = $lastLogon
                WhenCreated        = $created
                DaysUnused         = $days
                InactiveDays       = $InactiveDays
            }
            Detail   = $detail
        }
    }
}
