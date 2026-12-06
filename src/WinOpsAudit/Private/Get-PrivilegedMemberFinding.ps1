function Get-PrivilegedMemberFinding {
    <#
    .SYNOPSIS
    Finds the accounts in the privileged groups, nested groups and primary groups included:
    rule AD-003.

    .DESCRIPTION
    Private helper. It does not search the directory itself: -GetMember is a script block that,
    given a group, returns the entries that are in it. The cmdlet passes one that asks the
    directory; the tests pass one over prepared groups.

    For each privileged group, it walks down, breadth first: the members of the group, then the
    members of each group inside it, and so on. Breadth first means the first time an account
    turns up is by the shortest path, and that path is what the finding shows ("Lab-Helpdesk-Leads
    > Lab-IT-Admins > Domain Admins"): it is what has to change to take the privilege away.

    - "In a group" means listed as a member, or having it as primary group. A primary group does
      not list its members (a user whose primary group is Domain Admins is not in the member list
      of Domain Admins), so -GetMember must return both. Via says which one it was.
    - Every group visited is remembered, so two groups that contain each other do not make the
      walk go round forever.
    - A privileged group inside another one (Domain Admins is in Administrators) is not walked
      into: its members are reported once, at that group. Removing them there removes them from
      both.
    - Disabled accounts are left out unless -IncludeDisabled. Only user and computer accounts are
      reported; other members, such as contacts or accounts of other domains, are not.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        # The privileged groups that exist in this domain, as entries with sAMAccountName and
        # objectSid, in the order their findings should come.
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [pscustomobject[]] $PrivilegedGroup,

        # Takes a group (as ConvertFrom-DirectoryEntry gives it) and returns the entries that are
        # in it, by member list or by primary group, with sAMAccountName, objectSid, objectClass,
        # userAccountControl and primaryGroupID.
        [Parameter(Mandatory)]
        [scriptblock] $GetMember,

        [switch] $IncludeDisabled
    )

    $privileged = @{}
    foreach ($group in $PrivilegedGroup) {
        $privileged[$group.DistinguishedName] = $true
    }

    foreach ($group in $PrivilegedGroup) {
        $top = ConvertFrom-DirectoryEntry -Entry $group
        $visited = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        $reported = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        $null = $visited.Add($top.DistinguishedName)
        # Each item: a group to read, and the names from it up to the privileged group.
        $pending = [System.Collections.Generic.Queue[object]]::new()
        $pending.Enqueue([pscustomobject]@{ Group = $top; Path = @($top.Name) })

        while ($pending.Count -gt 0) {
            $current = $pending.Dequeue()
            $members = @(& $GetMember $current.Group | Where-Object { $_ } | ConvertFrom-DirectoryEntry | Sort-Object -Property DistinguishedName)
            foreach ($member in $members) {
                if ($member.ObjectClass -eq 'Group') {
                    if ($privileged.ContainsKey($member.DistinguishedName) -or -not $visited.Add($member.DistinguishedName)) {
                        continue
                    }
                    $pending.Enqueue([pscustomobject]@{ Group = $member; Path = @($member.Name) + $current.Path })
                    continue
                }
                if ($member.ObjectClass -notin 'User', 'Computer' -or (-not $IncludeDisabled -and -not $member.Enabled)) {
                    continue
                }
                if (-not $reported.Add($member.DistinguishedName)) {
                    continue
                }

                # Only a group of the domain (S-1-5-21-...) can be a primary group; a built-in
                # group (S-1-5-32-...) cannot.
                $primaryGroupId = @($member.Entry.primaryGroupID)[0]
                $isPrimary = $current.Group.Sid -like 'S-1-5-21-*' -and "$primaryGroupId" -eq "$($current.Group.Rid)"
                $path = $current.Path -join ' > '
                $detail = if ($isPrimary -and $current.Path.Count -eq 1) {
                    "$($top.Name) is its primary group: a member without being in the group's member list."
                } elseif ($isPrimary) {
                    "$($current.Group.Name) is its primary group, and that group is in $($top.Name): $path."
                } elseif ($current.Path.Count -eq 1) {
                    "A direct member of $($top.Name)."
                } else {
                    "In $($top.Name) through nested groups: $path."
                }

                [pscustomobject]@{
                    Rule     = 'AD-003'
                    Account  = $member
                    Evidence = [pscustomobject]@{
                        Group    = $top.Name
                        GroupSid = $top.Sid
                        Path     = $path
                        Via      = if ($isPrimary) { 'PrimaryGroup' } else { 'Member' }
                    }
                    Detail   = $detail
                }
            }
        }
    }
}
