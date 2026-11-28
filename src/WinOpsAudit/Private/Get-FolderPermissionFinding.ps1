function Get-FolderPermissionFinding {
    <#
    .SYNOPSIS
    Judges the permissions of one folder: rules ACL-001, ACL-002 and ACL-003.

    .DESCRIPTION
    Private helper. Reads nothing from the system: it gets the folder as Get-FolderSecurity
    gives it and a script block that says what kind of account a SID is, and returns one raw
    finding per problem. So every rule is tested on any system with prepared data.

    - ACL-001: the folder does not inherit from its parent. Not for the audited root, where a
      share usually starts its own permissions on purpose.
    - ACL-002: an entry set by hand (not inherited) allows access to a user account. When the
      person leaves, the entry stays, and nobody knows who has access to what.
    - ACL-003: an entry set by hand lets an identity outside the allowed list change the
      permissions or take ownership: that is what full control adds to modify.

    An inherited entry is judged on the folder where it was set, once, not on every folder
    below. At the audited root that folder is outside the audit, so the root judges what it
    inherits too. Deny entries take access away, so none of these rules is about them.
    Identities are compared by SID, never by name.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        # A folder as Get-FolderSecurity returns it: Path, InheritanceProtected and Entries.
        [Parameter(Mandatory)]
        [pscustomobject] $Folder,

        # The folder is the root of the audit.
        [switch] $IsRoot,

        # The SIDs that may have full control. Domain Admins (RID 512) of any domain may too.
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [string[]] $AllowedFullControl,

        # Takes a SID and returns an object with Name and AccountType (User, Group, WellKnown,
        # Computer, Unknown or Other).
        [Parameter(Mandatory)]
        [scriptblock] $ResolveAccount
    )

    # Never a person, whatever the lookup says: Everyone, CREATOR OWNER and the other creator
    # SIDs, SYSTEM, LOCAL SERVICE, NETWORK SERVICE, Authenticated Users, the BUILTIN groups and
    # the service SIDs (NT SERVICE\TrustedInstaller and the like).
    $neverAUser = '^S-1-(1-0|3-\d+|5-(11|18|19|20)|5-32-\d+|5-80(-\d+)+)$'
    $domainAdmins = '^S-1-5-21-\d+-\d+-\d+-512$'
    $writeDac = 0x40000L
    $writeOwner = 0x80000L
    $fullControl = 0x1F01FFL

    if ($Folder.InheritanceProtected -and -not $IsRoot) {
        [pscustomobject]@{
            Rule        = 'ACL-001'
            Identity    = $null
            Sid         = $null
            AccountType = $null
            Rights      = $null
            IsInherited = $null
            AppliesTo   = $null
            Detail      = 'Inheritance is broken: the permissions of the parent folder no longer reach this one.'
        }
    }

    foreach ($entry in $Folder.Entries) {
        if ($entry.Type -ne 'Allow') {
            continue
        }
        if ($entry.IsInherited -and -not $IsRoot) {
            continue
        }

        $mask = Expand-GenericRight -Mask $entry.AccessMask
        $account = & $ResolveAccount $entry.Sid
        $where = if ($entry.IsInherited) { ' Inherited from above the audited folder.' } else { '' }
        $finding = @{
            Identity    = if ($account.Name) { $account.Name } else { $entry.Sid }
            Sid         = $entry.Sid
            AccountType = $account.AccountType
            Rights      = Format-FileSystemRight -Mask $mask
            IsInherited = $entry.IsInherited
            AppliesTo   = Format-AppliesTo -InheritanceFlags $entry.InheritanceFlags -PropagationFlags $entry.PropagationFlags
        }

        if ($account.AccountType -eq 'User' -and $entry.Sid -notmatch $neverAUser) {
            $detail = 'Granted to a user account: when the person leaves, the entry stays. Grant it to a group instead.'
            [pscustomobject](@{ Rule = 'ACL-002'; Detail = $detail + $where } + $finding)
        }

        $allowed = $AllowedFullControl -contains $entry.Sid -or $entry.Sid -match $domainAdmins
        if (($mask -band ($writeDac -bor $writeOwner)) -and -not $allowed) {
            $detail = if (($mask -band $fullControl) -eq $fullControl) {
                'Full control: it can change the permissions and take ownership. Modify is enough to work with the files.'
            } elseif ($mask -band $writeDac -and $mask -band $writeOwner) {
                'It can change the permissions and take ownership, as with full control. Modify is enough to work with the files.'
            } elseif ($mask -band $writeDac) {
                'It can change the permissions, as with full control. Modify is enough to work with the files.'
            } else {
                'It can take ownership, and then change the permissions, as with full control. Modify is enough to work with the files.'
            }
            [pscustomobject](@{ Rule = 'ACL-003'; Detail = $detail + $where } + $finding)
        }
    }
}
