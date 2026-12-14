# The Active Directory audit. The rules judge prepared entries, written the way
# Search-LdapDirectory returns them (every attribute an array of strings), so they run on Linux
# and Windows with a fixed clock. The cmdlet is tested with the two LDAP helpers replaced by a
# small made-up directory. What it does against a real directory server is in Lab.Tests.ps1,
# against the test lab.

# Variables set in BeforeAll are read in the It blocks, which the analyzer does not follow; and
# the New- helper only builds objects in memory.
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: set in BeforeAll, read in It.')]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
    Justification = 'The helpers make objects in memory; they change nothing on the system.')]
param()

BeforeAll {
    $manifest = Join-Path $PSScriptRoot '../src/WinOpsAudit/WinOpsAudit.psd1'
    Import-Module $manifest -Force

    $domain = 'S-1-5-21-1004336348-1177238915-682003330'
    $now = [datetime]::new(2026, 12, 1, 12, 0, 0, [System.DateTimeKind]::Utc)
    # userAccountControl flags, as Microsoft documents them.
    $uac = @{
        Disabled     = 0x2
        Normal       = 0x200
        Workstation  = 0x1000
        ServerTrust  = 0x2000
        NeverExpires = 0x10000
        Delegation   = 0x80000
    }

    # An entry as Search-LdapDirectory returns it. Days are counted back from $now; a date left
    # out is a value the entry does not have.
    function New-TestEntry {
        param(
            [string] $Name,
            [string] $Ou = 'OU=People,OU=Lab',
            [long] $Rid = 1100,
            [string] $Sid,
            [ValidateSet('User', 'Computer', 'Group', 'Contact')]
            [string] $Kind = 'User',
            [long] $Flags = 0x200,
            [object] $LastLogonDaysAgo,
            [object] $CreatedDaysAgo = 1000,
            [string[]] $ServicePrincipalName = @(),
            [object] $PwdLastSetDaysAgo,
            [long] $PrimaryGroupId = 513
        )
        $classes = switch ($Kind) {
            'User' { 'top', 'person', 'organizationalPerson', 'user' }
            'Computer' { 'top', 'person', 'organizationalPerson', 'user', 'computer' }
            'Group' { 'top', 'group' }
            'Contact' { 'top', 'person', 'organizationalPerson', 'contact' }
        }
        $isAccount = $Kind -in 'User', 'Computer'
        [pscustomobject][ordered]@{
            DistinguishedName    = "CN=$Name,$Ou,DC=contoso,DC=test"
            sAMAccountName       = [string[]]@($Name)
            objectSid            = [string[]]@(if ($Sid) { $Sid } elseif ($Kind -ne 'Contact') { "$domain-$Rid" })
            objectClass          = [string[]]$classes
            userAccountControl   = [string[]]@(if ($isAccount) { "$Flags" })
            lastLogonTimestamp   = [string[]]@(if ($null -ne $LastLogonDaysAgo) { "$($now.AddDays(-$LastLogonDaysAgo).ToFileTimeUtc())" })
            whenCreated          = [string[]]@(if ($null -ne $CreatedDaysAgo) { $now.AddDays(-$CreatedDaysAgo).ToString("yyyyMMddHHmmss'.0Z'", [cultureinfo]::InvariantCulture) })
            servicePrincipalName = [string[]]$ServicePrincipalName
            pwdLastSet           = [string[]]@(if ($null -ne $PwdLastSetDaysAgo) { "$($now.AddDays(-$PwdLastSetDaysAgo).ToFileTimeUtc())" } elseif ($isAccount) { '0' })
            primaryGroupID       = [string[]]@(if ($isAccount) { "$PrimaryGroupId" })
        }
    }

    # Runs a private helper of the module with the parameters given.
    function Invoke-Private {
        param([string] $Command, [hashtable] $Arguments = @{})
        @(InModuleScope WinOpsAudit -Parameters @{ Command = $Command; Arguments = $Arguments } { & $Command @Arguments })
    }

    # AD-003 over a made-up set of groups: $Members gives, by group name, the entries in it.
    # -GetMember fails after 50 calls, so a walk that went round forever fails the test instead
    # of hanging it.
    function Get-MemberFinding {
        param([object[]] $Privileged, [hashtable] $Members, [switch] $IncludeDisabled)
        $calls = [ref] 0
        # The closure keeps its own copy of the variables it uses.
        $lookup = $Members
        $getMember = {
            param($Group)
            $calls.Value++
            if ($calls.Value -gt 50) {
                throw 'The walk does not end.'
            }
            if ($lookup.ContainsKey($Group.Name)) {
                $lookup[$Group.Name]
            }
        }.GetNewClosure()
        Invoke-Private Get-PrivilegedMemberFinding @{ PrivilegedGroup = $Privileged; GetMember = $getMember; IncludeDisabled = [bool]$IncludeDisabled }
    }

    $group = @{
        Administrators = New-TestEntry -Name 'Administrators' -Kind Group -Sid 'S-1-5-32-544' -Ou 'CN=Builtin'
        DomainAdmins   = New-TestEntry -Name 'Domain Admins' -Kind Group -Rid 512 -Ou 'CN=Users'
        BackupOps      = New-TestEntry -Name 'Backup Operators' -Kind Group -Sid 'S-1-5-32-551' -Ou 'CN=Builtin'
        ITAdmins       = New-TestEntry -Name 'Lab-IT-Admins' -Kind Group -Rid 1201 -Ou 'OU=Groups,OU=Lab'
        HelpdeskLeads  = New-TestEntry -Name 'Lab-Helpdesk-Leads' -Kind Group -Rid 1202 -Ou 'OU=Groups,OU=Lab'
        Staff          = New-TestEntry -Name 'Lab-Staff' -Kind Group -Rid 1203 -Ou 'OU=Groups,OU=Lab'
        LoopA          = New-TestEntry -Name 'Lab-Loop-A' -Kind Group -Rid 1205 -Ou 'OU=Groups,OU=Lab'
        LoopB          = New-TestEntry -Name 'Lab-Loop-B' -Kind Group -Rid 1206 -Ou 'OU=Groups,OU=Lab'
    }
}

AfterAll {
    Remove-Module WinOpsAudit -ErrorAction Ignore
}

Describe 'Values as the directory gives them' {
    It 'reads a FILETIME as a UTC date: 116444736000000000 is the start of 1970' {
        $date = Invoke-Private ConvertFrom-FileTime @{ Value = '116444736000000000' }
        $date | Should -Be ([datetime]::new(1970, 1, 1, 0, 0, 0, [System.DateTimeKind]::Utc))
        $date[0].Kind | Should -Be 'Utc'
    }

    It 'reads the FILETIME "<Value>" as never, not as a date' -ForEach @(
        @{ Value = '0' }
        @{ Value = '9223372036854775807' }
        @{ Value = '' }
        @{ Value = 'yesterday' }
        @{ Value = '-5' }
        @{ Value = '9000000000000000000' }
    ) {
        Invoke-Private ConvertFrom-FileTime @{ Value = $Value } | Should -BeNullOrEmpty
    }

    It 'reads the GeneralizedTime <Value> as a UTC date' -ForEach @(
        @{ Value = '20261206113432.0Z' }
        @{ Value = '20261206113432Z' }
    ) {
        $date = Invoke-Private ConvertFrom-GeneralizedTime @{ Value = $Value }
        $date | Should -Be ([datetime]::new(2026, 12, 6, 11, 34, 32, [System.DateTimeKind]::Utc))
        $date[0].Kind | Should -Be 'Utc'
    }

    It 'reads a GeneralizedTime it does not understand as unknown' {
        Invoke-Private ConvertFrom-GeneralizedTime @{ Value = '06/12/2026' } | Should -BeNullOrEmpty
    }

    # The bytes are what the test lab returned for these two groups.
    It 'reads the SID bytes of <Name> as <Sid>, and writes them back the same for a filter' -ForEach @(
        @{ Name = 'BUILTIN\Administrators'; Hex = '01-02-00-00-00-00-00-05-20-00-00-00-20-02-00-00'; Sid = 'S-1-5-32-544' }
        @{ Name = 'Domain Admins'; Hex = '01-05-00-00-00-00-00-05-15-00-00-00-22-43-90-61-90-10-30-8A-0F-2F-D8-20-00-02-00-00'; Sid = 'S-1-5-21-1636844322-2318405776-551038735-512' }
    ) {
        $bytes = [byte[]]@($Hex -split '-' | ForEach-Object { [Convert]::ToByte($_, 16) })
        Invoke-Private ConvertFrom-BinarySid @{ Bytes = $bytes } | Should -Be $Sid
        Invoke-Private ConvertTo-LdapFilterValue @{ Sid = $Sid } | Should -Be ('\' + ($Hex -split '-' -join '\')).ToLowerInvariant()
    }

    It 'refuses <Count> bytes that are not a SID' -ForEach @(
        @{ Count = 7; Hex = '01-01-00-00-00-00-00' }
        @{ Count = 12; Hex = '01-02-00-00-00-00-00-05-20-00-00-00' }
    ) {
        $bytes = [byte[]]@($Hex -split '-' | ForEach-Object { [Convert]::ToByte($_, 16) })
        { Invoke-Private ConvertFrom-BinarySid @{ Bytes = $bytes } } | Should -Throw '*not a SID*'
    }

    It 'refuses a SID with a part that does not fit in 32 bits' {
        { Invoke-Private ConvertTo-LdapFilterValue @{ Sid = 'S-1-5-21-4294967296' } } | Should -Throw '*does not fit in 32 bits*'
    }

    # Name is what the test is called: the null character cannot go in the XML test report.
    It 'escapes <Name> for a filter as <Expected>' -ForEach @(
        @{ Name = 'CN=Smith\, John (IT),OU=Lab'; Text = 'CN=Smith\, John (IT),OU=Lab'; Expected = 'CN=Smith\5c, John \28IT\29,OU=Lab' }
        @{ Name = 'Admins*'; Text = 'Admins*'; Expected = 'Admins\2a' }
        @{ Name = 'a null character'; Text = "before$([char]0)after"; Expected = 'before\00after' }
        @{ Name = 'a plain DN'; Text = 'CN=Domain Admins,CN=Users,DC=contoso,DC=test'; Expected = 'CN=Domain Admins,CN=Users,DC=contoso,DC=test' }
    ) {
        Invoke-Private ConvertTo-LdapFilterValue @{ Text = $Text } | Should -Be $Expected
    }

    It 'reads name, SID, kind and state from an entry; a computer is not taken for a user' {
        $computer = New-TestEntry -Name 'old01$' -Kind Computer -Rid 1300 -Flags ($uac.Workstation -bor $uac.Disabled)
        $info = Invoke-Private ConvertFrom-DirectoryEntry @{ Entry = $computer }
        $info.Name | Should -Be 'old01$'
        $info.Sid | Should -Be "$domain-1300"
        $info.Rid | Should -Be 1300
        $info.ObjectClass | Should -Be 'Computer'
        $info.Flags | Should -Be ($uac.Workstation -bor $uac.Disabled)
        $info.Enabled | Should -BeFalse
        $groupInfo = Invoke-Private ConvertFrom-DirectoryEntry @{ Entry = $group.DomainAdmins }
        $groupInfo.ObjectClass | Should -Be 'Group'
        $groupInfo.Flags | Should -Be 0
        $groupInfo.Rid | Should -Be 512
    }
}

Describe 'Active Directory rules' {
    Context 'Accounts not used for a long time' {
        BeforeAll {
            function Get-Inactive {
                param([object[]] $Account, [int] $Days = 90, [switch] $IncludeDisabled)
                Invoke-Private Get-InactiveAccountFinding @{ Account = $Account; Now = $now; InactiveDays = $Days; IncludeDisabled = [bool]$IncludeDisabled }
            }
        }

        It 'flags an account last used 120 days ago, with a threshold of 90 (@ad-001)' {
            $findings = Get-Inactive -Account (New-TestEntry -Name 'oscar.old' -LastLogonDaysAgo 120)
            $findings.Count | Should -Be 1
            $findings[0].Rule | Should -Be 'AD-001'
            $findings[0].Account.Name | Should -Be 'oscar.old'
            $findings[0].Evidence.NeverSignedIn | Should -BeFalse
            $findings[0].Evidence.LastLogonTimestamp | Should -Be $now.AddDays(-120)
            $findings[0].Evidence.DaysUnused | Should -Be 120
            $findings[0].Evidence.InactiveDays | Should -Be 90
            $findings[0].Detail | Should -Match '^Not used for 120 days: .* on 2026-08-03, and that date can be up to 14 days behind'
        }

        It 'does not flag an account used 30 days ago (@ad-001)' {
            Get-Inactive -Account (New-TestEntry -Name 'anna.recent' -LastLogonDaysAgo 30) | Should -BeNullOrEmpty
        }

        It 'flags an account last used exactly as many days ago as the threshold (@ad-001)' {
            (Get-Inactive -Account (New-TestEntry -Name 'edge' -LastLogonDaysAgo 90)).Count | Should -Be 1
            Get-Inactive -Account (New-TestEntry -Name 'edge' -LastLogonDaysAgo 89.9) | Should -BeNullOrEmpty
        }

        It 'follows the threshold it is given (@ad-001)' {
            Get-Inactive -Account (New-TestEntry -Name 'oscar.old' -LastLogonDaysAgo 120) -Days 180 | Should -BeNullOrEmpty
            @(Get-Inactive -Account (New-TestEntry -Name 'anna.recent' -LastLogonDaysAgo 30) -Days 20).Count | Should -Be 1
            (Get-Inactive -Account (New-TestEntry -Name 'anna.recent' -LastLogonDaysAgo 1) -Days 1).Detail | Should -Match '^Not used for 1 day: '
        }

        It 'flags an account that never signed in and was created a year ago, as never used (@ad-001)' {
            $findings = Get-Inactive -Account (New-TestEntry -Name 'never' -CreatedDaysAgo 365)
            $findings.Count | Should -Be 1
            $findings[0].Evidence.NeverSignedIn | Should -BeTrue
            $findings[0].Evidence.LastLogonTimestamp | Should -BeNullOrEmpty
            $findings[0].Evidence.WhenCreated | Should -Be $now.AddDays(-365)
            $findings[0].Evidence.DaysUnused | Should -Be 365
            $findings[0].Detail | Should -Be 'Never signed in, and created 365 days ago, on 2025-12-01.'
        }

        It 'does not flag an account that never signed in and was created yesterday (@ad-001)' {
            Get-Inactive -Account (New-TestEntry -Name 'new.hire' -CreatedDaysAgo 1) | Should -BeNullOrEmpty
        }

        It 'takes a lastLogonTimestamp of 0 for never signed in (@ad-001)' {
            $entry = New-TestEntry -Name 'zero' -CreatedDaysAgo 365
            $entry.lastLogonTimestamp = [string[]]@('0')
            (Get-Inactive -Account $entry)[0].Evidence.NeverSignedIn | Should -BeTrue
        }

        It 'reports an account that never signed in when the date it was created cannot be read (@ad-001)' {
            $findings = Get-Inactive -Account (New-TestEntry -Name 'unknown' -CreatedDaysAgo $null)
            $findings.Count | Should -Be 1
            $findings[0].Evidence.WhenCreated | Should -BeNullOrEmpty
            $findings[0].Detail | Should -Be 'Never signed in, and when it was created cannot be read.'
        }

        It 'leaves out a disabled account, unless asked to include it (@ad-001)' {
            $disabled = New-TestEntry -Name 'gone' -LastLogonDaysAgo 400 -Flags ($uac.Normal -bor $uac.Disabled)
            Get-Inactive -Account $disabled | Should -BeNullOrEmpty
            (Get-Inactive -Account $disabled -IncludeDisabled).Count | Should -Be 1
        }

        It 'never flags Guest or krbtgt, found by their RID whatever their name (@ad-001)' {
            $guest = New-TestEntry -Name 'Invitado' -Rid 501 -Flags ($uac.Normal -bor $uac.Disabled -bor $uac.NeverExpires)
            $tickets = New-TestEntry -Name 'tickets' -Rid 502 -Flags ($uac.Normal -bor $uac.Disabled)
            Get-Inactive -Account $guest, $tickets -IncludeDisabled | Should -BeNullOrEmpty
            # The same accounts with another RID would be reported.
            $other = New-TestEntry -Name 'krbtgt' -Rid 1500 -Flags ($uac.Normal -bor $uac.Disabled)
            (Get-Inactive -Account $other -IncludeDisabled).Count | Should -Be 1
        }

        It 'never flags a computer account, even when one is passed in (@ad-001)' {
            Get-Inactive -Account (New-TestEntry -Name 'old01$' -Kind Computer -Flags $uac.Workstation -LastLogonDaysAgo 400) | Should -BeNullOrEmpty
        }
    }

    Context 'Passwords that never expire' {
        BeforeAll {
            function Get-NeverExpiring {
                param([object[]] $Account, [switch] $IncludeDisabled)
                Invoke-Private Get-PasswordNeverExpiresFinding @{ Account = $Account; Now = $now; IncludeDisabled = [bool]$IncludeDisabled }
            }
        }

        It 'flags a password that never expires on an account with no service principal name (@ad-002)' {
            $findings = Get-NeverExpiring -Account (New-TestEntry -Name 'pat.forever' -Flags ($uac.Normal -bor $uac.NeverExpires) -PwdLastSetDaysAgo 400)
            $findings.Count | Should -Be 1
            $findings[0].Rule | Should -Be 'AD-002'
            $findings[0].Evidence.UserAccountControl | Should -Be ($uac.Normal -bor $uac.NeverExpires)
            $findings[0].Evidence.HasServicePrincipalName | Should -BeFalse
            $findings[0].Evidence.PasswordLastSet | Should -Be $now.AddDays(-400)
            $findings[0].Evidence.PasswordAgeDays | Should -Be 400
            $findings[0].Detail | Should -Match "taken for a person's\. It was last set 400 days ago, on 2025-10-27\.$"
        }

        It 'says today, and 1 day, in plain words (@ad-002)' {
            $today = Get-NeverExpiring -Account (New-TestEntry -Name 'pat.new' -Flags ($uac.Normal -bor $uac.NeverExpires) -PwdLastSetDaysAgo 0)
            $today.Detail | Should -Match 'It was last set today, on 2026-12-01\.$'
            $yesterday = Get-NeverExpiring -Account (New-TestEntry -Name 'pat.new' -Flags ($uac.Normal -bor $uac.NeverExpires) -PwdLastSetDaysAgo 1)
            $yesterday.Detail | Should -Match 'It was last set 1 day ago, on 2026-11-30\.$'
        }

        It 'does not flag the same flag on an account with a service principal name (@ad-002)' {
            $service = New-TestEntry -Name 'svc-backup' -Flags ($uac.Normal -bor $uac.NeverExpires) -ServicePrincipalName 'backup/app01.contoso.test'
            Get-NeverExpiring -Account $service | Should -BeNullOrEmpty
        }

        It 'does not flag a password that expires (@ad-002)' {
            Get-NeverExpiring -Account (New-TestEntry -Name 'anna.recent') | Should -BeNullOrEmpty
        }

        It 'leaves out a disabled account unless asked, and never Guest (@ad-002)' {
            $disabled = New-TestEntry -Name 'gone' -Flags ($uac.Normal -bor $uac.NeverExpires -bor $uac.Disabled)
            $guest = New-TestEntry -Name 'Guest' -Rid 501 -Flags ($uac.Normal -bor $uac.NeverExpires -bor $uac.Disabled)
            Get-NeverExpiring -Account $disabled, $guest | Should -BeNullOrEmpty
            (Get-NeverExpiring -Account $disabled, $guest -IncludeDisabled).Account.Name | Should -Be 'gone'
        }

        It 'gives no date when the password must be changed at the next sign-in (@ad-002)' {
            $findings = Get-NeverExpiring -Account (New-TestEntry -Name 'reset' -Flags ($uac.Normal -bor $uac.NeverExpires))
            $findings[0].Evidence.PasswordLastSet | Should -BeNullOrEmpty
            $findings[0].Detail | Should -Match "taken for a person's\.$"
        }

        It 'never flags a computer account, even when one is passed in (@ad-002)' {
            Get-NeverExpiring -Account (New-TestEntry -Name 'app02$' -Kind Computer -Flags ($uac.Workstation -bor $uac.NeverExpires)) | Should -BeNullOrEmpty
        }
    }

    Context 'Members of the privileged groups' {
        It 'flags a member through two nested groups, with the path (@ad-003)' {
            $nora = New-TestEntry -Name 'nora.nested' -Rid 1101
            $findings = Get-MemberFinding -Privileged $group.DomainAdmins -Members @{
                'Domain Admins'      = $group.ITAdmins
                'Lab-IT-Admins'      = $group.HelpdeskLeads
                'Lab-Helpdesk-Leads' = $nora
            }
            $findings.Count | Should -Be 1
            $findings[0].Rule | Should -Be 'AD-003'
            $findings[0].Account.Name | Should -Be 'nora.nested'
            $findings[0].Evidence.Group | Should -Be 'Domain Admins'
            $findings[0].Evidence.GroupSid | Should -Be "$domain-512"
            $findings[0].Evidence.Path | Should -Be 'Lab-Helpdesk-Leads > Lab-IT-Admins > Domain Admins'
            $findings[0].Evidence.Via | Should -Be 'Member'
            $findings[0].Detail | Should -Be 'In Domain Admins through nested groups: Lab-Helpdesk-Leads > Lab-IT-Admins > Domain Admins.'
        }

        It 'flags a member through the primary group only, who is in no member list (@ad-003)' {
            $paul = New-TestEntry -Name 'paul.primary' -Rid 1102 -PrimaryGroupId 512
            $findings = Get-MemberFinding -Privileged $group.DomainAdmins -Members @{ 'Domain Admins' = $paul }
            $findings.Count | Should -Be 1
            $findings[0].Evidence.Via | Should -Be 'PrimaryGroup'
            $findings[0].Evidence.Path | Should -Be 'Domain Admins'
            $findings[0].Detail | Should -Match '^Domain Admins is its primary group'
        }

        It 'flags a primary group that is itself inside a privileged group (@ad-003)' {
            $user = New-TestEntry -Name 'ivan.it' -Rid 1103 -PrimaryGroupId 1201
            $findings = Get-MemberFinding -Privileged $group.DomainAdmins -Members @{
                'Domain Admins' = $group.ITAdmins
                'Lab-IT-Admins' = $user
            }
            $findings[0].Evidence.Via | Should -Be 'PrimaryGroup'
            $findings[0].Evidence.Path | Should -Be 'Lab-IT-Admins > Domain Admins'
            $findings[0].Detail | Should -Be 'Lab-IT-Admins is its primary group, and that group is in Domain Admins: Lab-IT-Admins > Domain Admins.'
        }

        It 'does not flag the members of groups that are not in a privileged one (@ad-003)' {
            $nick = New-TestEntry -Name 'nick.normal' -Rid 1104
            $admin = New-TestEntry -Name 'Administrator' -Rid 500 -Ou 'CN=Users'
            $findings = Get-MemberFinding -Privileged $group.DomainAdmins -Members @{
                'Domain Admins' = $admin
                'Lab-Staff'     = $nick
            }
            $findings.Account.Name | Should -Be 'Administrator'
            $findings[0].Detail | Should -Be 'A direct member of Domain Admins.'
        }

        It 'goes through two groups that contain each other without going round forever (@ad-003)' {
            $penny = New-TestEntry -Name 'penny.plain' -Rid 1105
            $findings = Get-MemberFinding -Privileged $group.DomainAdmins -Members @{
                'Domain Admins' = $group.LoopA
                'Lab-Loop-A'    = $group.LoopB, $penny
                'Lab-Loop-B'    = $group.LoopA
            }
            $findings.Count | Should -Be 1
            $findings[0].Evidence.Path | Should -Be 'Lab-Loop-A > Domain Admins'
        }

        It 'reports the members of a privileged group inside another one at the inner group only (@ad-003)' {
            $admin = New-TestEntry -Name 'Administrator' -Rid 500 -Ou 'CN=Users'
            $nora = New-TestEntry -Name 'nora.nested' -Rid 1101
            $findings = Get-MemberFinding -Privileged $group.Administrators, $group.DomainAdmins -Members @{
                'Administrators' = $group.DomainAdmins, $admin
                'Domain Admins'  = $nora
            }
            $findings | ForEach-Object { "$($_.Account.Name) in $($_.Evidence.Group)" } |
                Should -Be 'Administrator in Administrators', 'nora.nested in Domain Admins'
        }

        It 'gives one finding per privileged group, each by the shortest path (@ad-003)' {
            $admin = New-TestEntry -Name 'Administrator' -Rid 500 -Ou 'CN=Users'
            $findings = Get-MemberFinding -Privileged $group.DomainAdmins, $group.BackupOps -Members @{
                'Domain Admins'    = $group.ITAdmins, $admin
                'Lab-IT-Admins'    = $admin
                'Backup Operators' = $admin
            }
            $findings | ForEach-Object { "$($_.Evidence.Group): $($_.Evidence.Path)" } |
                Should -Be 'Domain Admins: Domain Admins', 'Backup Operators: Backup Operators'
        }

        It 'reports computers too, and leaves out disabled accounts unless asked (@ad-003)' {
            $server = New-TestEntry -Name 'srv01$' -Kind Computer -Rid 1400 -Flags $uac.Workstation
            $dave = New-TestEntry -Name 'dave.disabled' -Rid 1106 -Flags ($uac.Normal -bor $uac.Disabled)
            $members = @{ 'Domain Admins' = $server, $dave }
            $findings = Get-MemberFinding -Privileged $group.DomainAdmins -Members $members
            $findings.Account.Name | Should -Be 'srv01$'
            $findings[0].Account.ObjectClass | Should -Be 'Computer'
            (Get-MemberFinding -Privileged $group.DomainAdmins -Members $members -IncludeDisabled).Account.Name |
                Should -Be 'dave.disabled', 'srv01$'
        }

        It 'does not report members that are not accounts, such as contacts (@ad-003)' {
            $contact = New-TestEntry -Name 'Supplier' -Kind Contact
            Get-MemberFinding -Privileged $group.DomainAdmins -Members @{ 'Domain Admins' = $contact } | Should -BeNullOrEmpty
        }

        It 'finds nothing when the domain has none of the privileged groups (@ad-003)' {
            Get-MemberFinding -Privileged @() -Members @{} | Should -BeNullOrEmpty
        }
    }

    Context 'Unconstrained delegation' {
        BeforeAll {
            function Get-Delegation {
                param([object[]] $Account, [switch] $IncludeDisabled)
                Invoke-Private Get-DelegationFinding @{ Account = $Account; IncludeDisabled = [bool]$IncludeDisabled }
            }
        }

        It 'flags a computer trusted for unconstrained delegation (@ad-004)' {
            $findings = Get-Delegation -Account (New-TestEntry -Name 'app01$' -Kind Computer -Flags ($uac.Workstation -bor $uac.Delegation))
            $findings.Count | Should -Be 1
            $findings[0].Rule | Should -Be 'AD-004'
            $findings[0].Account.ObjectClass | Should -Be 'Computer'
            $findings[0].Evidence.Delegation | Should -Be 'Unconstrained'
            $findings[0].Evidence.UserAccountControl | Should -Be ($uac.Workstation -bor $uac.Delegation)
            $findings[0].Detail | Should -Match '^Trusted for unconstrained delegation'
        }

        It 'does not flag a domain controller, which has it by design (@ad-004)' {
            Get-Delegation -Account (New-TestEntry -Name 'DC1$' -Kind Computer -Flags ($uac.ServerTrust -bor $uac.Delegation)) |
                Should -BeNullOrEmpty
        }

        It 'flags a user account trusted for unconstrained delegation too (@ad-004)' {
            $findings = Get-Delegation -Account (New-TestEntry -Name 'svc-web' -Flags ($uac.Normal -bor $uac.Delegation))
            $findings[0].Account.ObjectClass | Should -Be 'User'
        }

        It 'does not flag a server without it (@ad-004)' {
            Get-Delegation -Account (New-TestEntry -Name 'web01$' -Kind Computer -Flags $uac.Workstation) | Should -BeNullOrEmpty
        }

        It 'leaves out a disabled account unless asked (@ad-004)' {
            $old = New-TestEntry -Name 'old01$' -Kind Computer -Flags ($uac.Workstation -bor $uac.Delegation -bor $uac.Disabled)
            Get-Delegation -Account $old | Should -BeNullOrEmpty
            (Get-Delegation -Account $old -IncludeDisabled).Count | Should -Be 1
        }
    }
}

Describe 'Get-WinOpsAuditAccount (@cmdlet.account)' {
    BeforeAll {
        # A small directory: one finding for each rule.
        $rootDse = [pscustomobject]@{ DistinguishedName = ''; defaultNamingContext = [string[]]@('DC=contoso,DC=test') }
        $domainHead = [pscustomobject]@{ DistinguishedName = 'DC=contoso,DC=test'; objectSid = [string[]]@($domain) }
        $directory = @{
            Unused       = New-TestEntry -Name 'oscar.old' -LastLogonDaysAgo 400
            NeverExpires = New-TestEntry -Name 'pat.forever' -Flags ($uac.Normal -bor $uac.NeverExpires) -PwdLastSetDaysAgo 30
            # The privileged groups every domain has; this one is not a forest root, so it has no
            # Enterprise Admins or Schema Admins.
            Groups       = @(
                $group.Administrators
                $group.DomainAdmins
                New-TestEntry -Name 'Account Operators' -Kind Group -Sid 'S-1-5-32-548' -Ou 'CN=Builtin'
                New-TestEntry -Name 'Server Operators' -Kind Group -Sid 'S-1-5-32-549' -Ou 'CN=Builtin'
                New-TestEntry -Name 'Print Operators' -Kind Group -Sid 'S-1-5-32-550' -Ou 'CN=Builtin'
                $group.BackupOps)
            Admin        = New-TestEntry -Name 'Administrator' -Rid 500 -Ou 'CN=Users' -LastLogonDaysAgo 1
            Delegation   = New-TestEntry -Name 'app01$' -Kind Computer -Flags ($uac.Workstation -bor $uac.Delegation) -Ou 'OU=Servers,OU=Lab'
        }
        $bitAnd = '1.2.840.113556.1.4.803'
        $password = [System.Net.NetworkCredential]::new('', 'not-a-real-password').SecurePassword
        $credential = [pscredential]::new('lab.reader@contoso.test', $password)
    }

    BeforeEach {
        Mock -ModuleName WinOpsAudit Get-CurrentTime { $now }
        # A connection object that never connects: the searches are replaced too.
        Mock -ModuleName WinOpsAudit Connect-LdapDirectory {
            [System.DirectoryServices.Protocols.LdapConnection]::new(
                [System.DirectoryServices.Protocols.LdapDirectoryIdentifier]::new('127.0.0.1', 1))
        }
        Mock -ModuleName WinOpsAudit Search-LdapDirectory {
            # Only the parameters a call passes exist here, so the root and the head of the
            # domain are told apart by what is always passed: the search base and the filter.
            if ($SearchBase -eq '') {
                return $rootDse
            }
            if ($Filter -eq '(objectClass=*)') {
                return $domainHead
            }
            if ($Filter -like '*lastLogonTimestamp*') {
                return $directory.Unused
            }
            if ($Filter -like '*:=65536)*') {
                return $directory.NeverExpires
            }
            if ($Filter -like '*:=524288)*') {
                return $directory.Delegation
            }
            if ($Filter -like '*objectSid=*') {
                return $directory.Groups
            }
            if ($Filter -like '*memberOf=CN=Domain Admins,*') {
                return $directory.Admin
            }
        }
    }

    It 'returns one object per finding, not text, with the severity of its rule' {
        $findings = @(Get-WinOpsAuditAccount -Server 'dc1.contoso.test')
        $findings[0].PSObject.TypeNames | Should -Contain 'WinOpsAudit.AccountFinding'
        $findings[0].PSObject.Properties.Name | Should -Be @(
            'Domain', 'Rule', 'Severity', 'Identity', 'ObjectClass', 'Enabled', 'DistinguishedName', 'Detail',
            'Evidence', 'Server', 'CheckedAt')
        $findings | ForEach-Object { "$($_.Rule) $($_.Severity) $($_.Identity)" } | Should -Be @(
            'AD-001 Medium oscar.old'
            'AD-002 Medium pat.forever'
            'AD-003 High Administrator'
            'AD-004 High app01$')
        $findings.Domain | Sort-Object -Unique | Should -Be 'contoso.test'
        $findings.Server | Sort-Object -Unique | Should -Be 'dc1.contoso.test'
        $findings.CheckedAt | Sort-Object -Unique | Should -Be $now
        $findings[3].ObjectClass | Should -Be 'Computer'
        $findings[3].DistinguishedName | Should -Be 'CN=app01$,OU=Servers,OU=Lab,DC=contoso,DC=test'
    }

    It 'filters on the server: enabled people only, by the bitwise matching rule' {
        Get-WinOpsAuditAccount -Server 'dc1.contoso.test' -Rule AD-002 | Out-Null
        Should -Invoke -ModuleName WinOpsAudit Search-LdapDirectory -Times 1 -Exactly -ParameterFilter {
            $Filter -eq "(&(objectCategory=person)(objectClass=user)(!(userAccountControl:${bitAnd}:=2))(userAccountControl:${bitAnd}:=65536))" -and
            $SearchBase -eq 'DC=contoso,DC=test'
        }
        Get-WinOpsAuditAccount -Server 'dc1.contoso.test' -Rule AD-002 -IncludeDisabled | Out-Null
        Should -Invoke -ModuleName WinOpsAudit Search-LdapDirectory -Times 1 -Exactly -ParameterFilter {
            $Filter -eq "(&(objectCategory=person)(objectClass=user)(userAccountControl:${bitAnd}:=65536))"
        }
    }

    It 'asks for the accounts not used since the threshold, and for those never used' {
        Get-WinOpsAuditAccount -Server 'dc1.contoso.test' -Rule AD-001 -InactiveDays 60 | Out-Null
        $cutoff = $now.AddDays(-60).ToFileTimeUtc()
        Should -Invoke -ModuleName WinOpsAudit Search-LdapDirectory -Times 1 -Exactly -ParameterFilter {
            $Filter -like "*(|(!(lastLogonTimestamp=*))(lastLogonTimestamp<=$cutoff)))" -and
            'lastLogonTimestamp' -in $Property -and 'whenCreated' -in $Property
        }
    }

    It 'finds the privileged groups by SID, and asks who is in each by member list or by primary group' {
        Get-WinOpsAuditAccount -Server 'dc1.contoso.test' -Rule AD-003 | Out-Null
        $administrators = '\01\02\00\00\00\00\00\05\20\00\00\00\20\02\00\00'
        Should -Invoke -ModuleName WinOpsAudit Search-LdapDirectory -Times 1 -Exactly -ParameterFilter {
            $Filter -like "(&(objectClass=group)(|(objectSid=$administrators)(objectSid=*" -and
            ([regex]::Matches($Filter, 'objectSid=')).Count -eq 8
        }
        Should -Invoke -ModuleName WinOpsAudit Search-LdapDirectory -Times 1 -Exactly -ParameterFilter {
            $Filter -eq '(|(memberOf=CN=Domain Admins,CN=Users,DC=contoso,DC=test)(primaryGroupID=512))'
        }
    }

    It 'runs only the rules asked for' {
        (Get-WinOpsAuditAccount -Server 'dc1.contoso.test' -Rule AD-004, AD-001).Rule | Should -Be 'AD-001', 'AD-004'
        Should -Invoke -ModuleName WinOpsAudit Search-LdapDirectory -Times 0 -Exactly -ParameterFilter { $Filter -like '*:=65536)*' }
    }

    It 'warns that lastLogonTimestamp can be 14 days behind when -InactiveDays is under 15' {
        $warnings = @(Get-WinOpsAuditAccount -Server 'dc1.contoso.test' -InactiveDays 10 3>&1 |
                Where-Object { $_ -is [System.Management.Automation.WarningRecord] })
        $warnings.Count | Should -Be 1
        $warnings[0].Message | Should -Match '^InactiveDays is 10: lastLogonTimestamp can be up to 14 days behind'
        @(Get-WinOpsAuditAccount -Server 'dc1.contoso.test' -InactiveDays 15 3>&1 |
                Where-Object { $_ -is [System.Management.Automation.WarningRecord] }).Count | Should -Be 0
        @(Get-WinOpsAuditAccount -Server 'dc1.contoso.test' -InactiveDays 10 -Rule AD-004 3>&1 |
                Where-Object { $_ -is [System.Management.Automation.WarningRecord] }).Count | Should -Be 0
    }

    It 'goes on with the other rules when one cannot be checked, and says which' {
        Mock -ModuleName WinOpsAudit Search-LdapDirectory -ParameterFilter { $Filter -like '*:=65536)*' } {
            throw [System.DirectoryServices.Protocols.DirectoryOperationException]::new('Insufficient access rights.')
        }
        $output = Get-WinOpsAuditAccount -Server 'dc1.contoso.test' -ErrorAction Continue 2>&1
        $problems = @($output | Where-Object { $_ -is [System.Management.Automation.ErrorRecord] })
        $findings = @($output | Where-Object { $_ -isnot [System.Management.Automation.ErrorRecord] })
        $problems.Count | Should -Be 1
        $problems[0].FullyQualifiedErrorId | Should -Be 'RuleFailed,Get-WinOpsAuditAccount'
        $problems[0].CategoryInfo.Category | Should -Be 'ReadError'
        $problems[0].TargetObject | Should -Be 'AD-002'
        $problems[0].Exception.Message | Should -Be 'Could not check AD-002 on dc1.contoso.test: Insufficient access rights.'
        $findings.Rule | Should -Be 'AD-001', 'AD-003', 'AD-004'
    }

    It 'returns nothing, and no error, when the directory has no findings' {
        Mock -ModuleName WinOpsAudit Search-LdapDirectory {
            if ($SearchBase -eq '') { return $rootDse }
            if ($Filter -eq '(objectClass=*)') { return $domainHead }
            if ($Filter -like '*objectSid=*') { return $directory.Groups }
        }
        Get-WinOpsAuditAccount -Server 'dc1.contoso.test' -ErrorVariable problems | Should -BeNullOrEmpty
        $problems.Count | Should -Be 0
    }

    It 'says AD-003 could not be checked when a privileged group every domain has cannot be read' {
        Mock -ModuleName WinOpsAudit Search-LdapDirectory -ParameterFilter { $Filter -like '*objectSid=*' } {
            $group.DomainAdmins
        }
        $output = Get-WinOpsAuditAccount -Server 'dc1.contoso.test' -Rule AD-003 -ErrorAction Continue 2>&1
        $problems = @($output | Where-Object { $_ -is [System.Management.Automation.ErrorRecord] })
        $problems.Count | Should -Be 1
        $problems[0].FullyQualifiedErrorId | Should -Be 'RuleFailed,Get-WinOpsAuditAccount'
        $problems[0].Exception.Message | Should -Be ('Could not check AD-003 on dc1.contoso.test: the privileged groups ' +
            'Administrators, Account Operators, Server Operators, Print Operators, Backup Operators cannot be read, and every domain has them.')
        @($output | Where-Object { $_ -isnot [System.Management.Automation.ErrorRecord] }) | Should -BeNullOrEmpty
    }

    It 'stops when the server does not say which domain it holds, instead of finding nothing' {
        Mock -ModuleName WinOpsAudit Search-LdapDirectory -ParameterFilter { $SearchBase -eq '' } {
            [pscustomobject]@{ DistinguishedName = ''; defaultNamingContext = [string[]]@() }
        }
        $problem = { Get-WinOpsAuditAccount -Server 'dc1.contoso.test' } |
            Should -Throw -ErrorId 'DomainUnreadable,Get-WinOpsAuditAccount' -PassThru
        $problem.Exception.Message | Should -Match '^Cannot read the domain on dc1\.contoso\.test: '
        Should -Invoke -ModuleName WinOpsAudit Search-LdapDirectory -Times 0 -Exactly -ParameterFilter { $Filter -ne '(objectClass=*)' }
    }

    It 'stops before reading anything when it cannot reach the directory, and says why' {
        Mock -ModuleName WinOpsAudit Connect-LdapDirectory {
            throw [System.DirectoryServices.Protocols.LdapException]::new(81, 'Cannot open LDAPS to dc1.contoso.test:636.')
        }
        $problem = { Get-WinOpsAuditAccount -Server 'dc1.contoso.test' } |
            Should -Throw -ErrorId 'DirectoryUnavailable,Get-WinOpsAuditAccount' -PassThru
        $problem.Exception.Message | Should -Be 'Cannot read the directory on dc1.contoso.test: Cannot open LDAPS to dc1.contoso.test:636.'
        $problem.CategoryInfo.Category | Should -Be 'ConnectionError'
        Should -Invoke -ModuleName WinOpsAudit Search-LdapDirectory -Times 0 -Exactly
    }

    It 'connects with the server, port, credential and CA folder it is given' {
        Get-WinOpsAuditAccount -Server '127.0.0.1' -Port 6636 -Credential $credential -TrustedCertificateDirectory 'out/lab/ca' -Rule AD-004 | Out-Null
        Should -Invoke -ModuleName WinOpsAudit Connect-LdapDirectory -Times 1 -Exactly -ParameterFilter {
            $Server -eq '127.0.0.1' -and $Port -eq 6636 -and $Credential.UserName -eq 'lab.reader@contoso.test' -and
            $TrustedCertificateDirectory -eq 'out/lab/ca'
        }
        Get-WinOpsAuditAccount -Server 'dc1.contoso.test' -Rule AD-004 | Out-Null
        # Without them, they are not passed at all: Connect-LdapDirectory signs in as the current user.
        Should -Invoke -ModuleName WinOpsAudit Connect-LdapDirectory -Times 1 -Exactly -ParameterFilter {
            $Port -eq 636 -and -not $PesterBoundParameters.ContainsKey('Credential') -and
            -not $PesterBoundParameters.ContainsKey('TrustedCertificateDirectory')
        }
    }

    It 'rejects a rule that is not an Active Directory one before doing anything' {
        { Get-WinOpsAuditAccount -Server 'dc1.contoso.test' -Rule 'ACL-001' } |
            Should -Throw -ErrorId 'ParameterArgumentValidationError,Get-WinOpsAuditAccount'
        Should -Invoke -ModuleName WinOpsAudit Connect-LdapDirectory -Times 0 -Exactly
    }

    It 'can be exported, and shows a short table by default' {
        $csv = Get-WinOpsAuditAccount -Server 'dc1.contoso.test' | ConvertTo-Csv
        ($csv | ConvertFrom-Csv).Count | Should -Be 4
        $table = Get-WinOpsAuditAccount -Server 'dc1.contoso.test' | Out-String -Width 300
        $table | Should -Match 'Rule\s+Severity\s+Identity\s+Detail'
        $table | Should -Not -Match 'DistinguishedName'
    }
}
