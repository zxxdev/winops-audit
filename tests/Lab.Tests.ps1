# The test lab (lab/): a Samba domain controller in a container, started by
# ./build.ps1 -Task LabUp. These tests read lab/seed.json, the same file the lab is made from,
# so what they check is exactly what was sown, and they read it with the module's own LDAP
# helpers, as the reader account: a normal user.
#
# The tests tagged Lab need the lab running. If it is not, they fail with the command that
# starts it; they are never skipped in silence. GitHub's Windows runners cannot run Linux
# containers, so CI runs them on Linux only (./build.ps1 -NoLab on Windows). The first block
# needs no lab and runs everywhere.

# Variables set in BeforeDiscovery and BeforeAll are read in the It blocks, which the analyzer
# does not follow.
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: set in BeforeAll, read in It.')]
param()

# The manifest is read as hashtables: each field of an object becomes a variable inside its test,
# and an optional field is read with an index ($_['primaryGroup']), which gives $null when the
# object does not have it (Pester runs the tests in strict mode).
BeforeDiscovery {
    $seed = Get-Content -LiteralPath (Join-Path $PSScriptRoot '../lab/seed.json') -Raw | ConvertFrom-Json -AsHashtable
    $everything = @($seed.users) + @($seed.groups) + @($seed.computers)
    # One test per finding the manifest expects, and one per healthy twin, named with the rules
    # they are about.
    $sown = foreach ($object in $everything) {
        foreach ($rule in $object['expect']) {
            @{ Name = $object['name']; Rule = $rule }
        }
    }
    $twins = foreach ($object in $everything | Where-Object { $_['why'] -match '^Healthy twin of (\S+?):' }) {
        $sick = $object['why'] -replace '^Healthy twin of (\S+?):.*', '$1'
        $rules = ($everything | Where-Object { $_['name'] -eq $sick })['expect']
        @{ Name = $object['name']; Sick = $sick; Rules = $rules -join ', ' }
    }
}

BeforeAll {
    $manifest = Join-Path $PSScriptRoot '../src/WinOpsAudit/WinOpsAudit.psd1'
    Import-Module $manifest -Force
    $seed = Get-Content -LiteralPath (Join-Path $PSScriptRoot '../lab/seed.json') -Raw | ConvertFrom-Json -AsHashtable
    $objects = @($seed.users) + @($seed.groups) + @($seed.computers)

    # userAccountControl flags (MS-ADTS 2.2.16).
    $flags = @{ Disabled = 0x2; DontExpirePassword = 0x10000; TrustedForDelegation = 0x80000 }
}

AfterAll {
    Remove-Module WinOpsAudit -ErrorAction Ignore
}

Describe 'The lab manifest (@lab.manifest)' {
    It 'sows only problems that the Active Directory rules of the catalog look for' {
        $known = (Get-WinOpsAuditRule -Area ActiveDirectory).Id
        $sown = @($objects | ForEach-Object { $_['expect'] }) | Sort-Object -Unique
        $sown | Should -Not -BeNullOrEmpty
        $sown | Should -BeIn $known
        $known | Should -BeIn $sown -Because 'every Active Directory rule needs a case in the lab'
    }

    It 'gives every problem a healthy twin, named as such, that no rule may report' {
        $twins = @($objects | Where-Object { $_['why'] -match '^Healthy twin of (\S+?):' })
        foreach ($twin in $twins) {
            @($twin['expect']).Count | Should -Be 0 -Because "$($twin['name']) is a healthy twin"
            $sick = $twin['why'] -replace '^Healthy twin of (\S+?):.*', '$1'
            $problem = $objects | Where-Object { $_['name'] -eq $sick }
            @($problem['expect']).Count | Should -BeGreaterThan 0 -Because "$sick has a twin, so it holds a problem"
        }
        # Every rule but the group loop's has a twin: AD-001, AD-002 and AD-004 once, AD-003 twice.
        $twinned = @($twins | ForEach-Object {
                $sick = $_['why'] -replace '^Healthy twin of (\S+?):.*', '$1'
                ($objects | Where-Object { $_['name'] -eq $sick })['expect']
            }) | Sort-Object -Unique
        $twinned | Should -Be (Get-WinOpsAuditRule -Area ActiveDirectory).Id
    }

    It 'names every object once, and every member is an object of the manifest' {
        $names = @($objects | ForEach-Object { $_['name'] })
        ($names | Sort-Object -Unique).Count | Should -Be $names.Count
        foreach ($group in $seed.groups) {
            $group['members'] | Should -BeIn $names -Because "the members of $($group['name']) must be sown too"
        }
        @($seed.users | Where-Object { $_['reader'] }).Count | Should -Be 1 -Because 'the tests read the lab with one account'
    }
}

Describe 'The test lab' -Tag 'Lab' {
    BeforeAll {
        $labFile = Join-Path $PSScriptRoot '../out/lab/lab.json'
        if (-not (Test-Path -LiteralPath $labFile)) {
            throw "The test lab is not running: $labFile does not exist. Start it with: ./build.ps1 -Task LabUp"
        }
        $lab = Get-Content -LiteralPath $labFile -Raw | ConvertFrom-Json
        $caDirectory = Join-Path (Split-Path -Parent $labFile) $lab.certificateAuthorityDirectory
        $password = [System.Net.NetworkCredential]::new('', $lab.readerPassword).SecurePassword
        $reader = [pscredential]::new($lab.readerUser, $password)
        $connect = @{ Server = $lab.server; Port = $lab.ldapsPort; Credential = $reader; TimeoutSeconds = 10 }

        try {
            $connection = InModuleScope WinOpsAudit -Parameters @{ Connect = $connect; Ca = $caDirectory } {
                Connect-LdapDirectory @Connect -TrustedCertificateDirectory $Ca
            }
        } catch {
            throw "The test lab does not answer on $($lab.server):$($lab.ldapsPort): $($_.Exception.Message) Start it again with: ./build.ps1 -Task LabUp"
        }

        # Searches the lab with the module's helper. With -WithPages, the "Page n" lines of
        # -Verbose come too, mixed with the entries.
        function Find-LabEntry {
            param(
                [string] $Filter,
                [string[]] $Property,
                [string] $SearchBase = $lab.baseDn,
                [string] $Scope = 'Subtree',
                [int] $PageSize = 500,
                [switch] $WithPages
            )
            $parameters = @{
                Connection = $connection; SearchBase = $SearchBase; Filter = $Filter
                Property = $Property; Scope = $Scope; PageSize = $PageSize
            }
            $output = InModuleScope WinOpsAudit -Parameters @{ Search = $parameters } { Search-LdapDirectory @Search -Verbose 4>&1 }
            if ($WithPages) {
                $output
            } else {
                $output | Where-Object { $_ -isnot [System.Management.Automation.VerboseRecord] }
            }
        }

        # Every account and group, by name, and their names by DN, from one search.
        # primaryGroupToken is worked out by the server: the number a primary group goes by.
        $attributes = 'sAMAccountName', 'userAccountControl', 'lastLogonTimestamp', 'member', 'memberOf',
        'primaryGroupID', 'primaryGroupToken', 'servicePrincipalName'
        $entries = @(Find-LabEntry -Filter '(|(objectClass=user)(objectClass=group))' -Property $attributes)
        $account = @{}
        $nameOf = @{}
        foreach ($entry in $entries) {
            $account[$entry.sAMAccountName[0]] = $entry
            $nameOf[$entry.DistinguishedName] = $entry.sAMAccountName[0]
        }
    }

    AfterAll {
        if ($connection) {
            $connection.Dispose()
        }
    }

    Context 'Connection (@lab.connection)' {
        It 'answers over LDAPS with the certificate checked against the lab CA' {
            $connection | Should -BeOfType [System.DirectoryServices.Protocols.LdapConnection]
            $connection.SessionOptions.SecureSocketLayer | Should -BeTrue
        }

        It 'is the lab started last, not one left from before' {
            $ou = Find-LabEntry -SearchBase "OU=Lab,$($lab.baseDn)" -Scope Base -Filter '(objectClass=*)' -Property description
            $ou.description | Should -Be $lab.runId
        }

        It 'refuses a password sent without TLS' {
            $identifier = [System.DirectoryServices.Protocols.LdapDirectoryIdentifier]::new($lab.server, $lab.ldapPort)
            $plain = [System.DirectoryServices.Protocols.LdapConnection]::new($identifier)
            try {
                $plain.SessionOptions.ProtocolVersion = 3
                $plain.AuthType = [System.DirectoryServices.Protocols.AuthType]::Basic
                $plain.Credential = $reader.GetNetworkCredential()
                $problem = ({ $plain.Bind() } | Should -Throw -PassThru).Exception
                while ($problem -isnot [System.DirectoryServices.Protocols.DirectoryOperationException] -and $problem.InnerException) {
                    $problem = $problem.InnerException
                }
                # The server answered, and its answer is no: it will not take a password in the
                # clear. This is the text .NET gives to LDAP result 8, strongAuthRequired; a bind
                # has no response object to read the code from.
                $problem | Should -BeOfType [System.DirectoryServices.Protocols.DirectoryOperationException]
                $problem.Message | Should -BeLike 'Strong authentication is required*'
            } finally {
                $plain.Dispose()
            }
        }

        It 'is refused when the lab CA is not trusted, because the certificate is checked' {
            {
                InModuleScope WinOpsAudit -Parameters @{ Connect = $connect } {
                    (Connect-LdapDirectory @Connect).Dispose()
                }
            } | Should -Throw '*Cannot open LDAPS*not trusted*'
        }

        It 'is read by a normal user, not an administrator' {
            $self = $account[($lab.readerUser -split '@')[0]]
            $self.primaryGroupID | Should -Be '513' -Because 'its primary group is Domain Users'
            $groups = @($self.memberOf | ForEach-Object { $nameOf[$_] })
            $groups | Should -Not -Contain 'Domain Admins'
            $groups | Should -Not -Contain 'Administrators'
            $groups | Should -Not -Contain 'Enterprise Admins'
        }

        It 'returns every entry when the results come in many small pages' {
            $output = @(Find-LabEntry -Filter '(objectClass=user)' -Property sAMAccountName -PageSize 2 -WithPages)
            $pages = @($output | Where-Object { $_ -is [System.Management.Automation.VerboseRecord] })
            $users = @($output | Where-Object { $_ -isnot [System.Management.Automation.VerboseRecord] })
            $expected = @($entries | Where-Object { $_.userAccountControl.Count -gt 0 })
            $users.Count | Should -Be $expected.Count
            ($users.sAMAccountName | Sort-Object -Unique).Count | Should -Be $users.Count
            $pages.Count | Should -BeGreaterOrEqual ([math]::Ceiling($users.Count / 2))
        }
    }

    Context 'Seeded objects (@lab.seeded)' {
        It 'user <name> is where the manifest says, with what it says' -ForEach $seed.users {
            $entry = $account[$name]
            $entry | Should -Not -BeNullOrEmpty
            $entry.DistinguishedName | Should -Be "CN=$name,$ou,$($lab.baseDn)"

            $uac = [int]$entry.userAccountControl[0]
            $uac -band $flags.Disabled | Should -Be 0 -Because 'every seeded account is enabled'
            [bool]($uac -band $flags.DontExpirePassword) | Should -Be ([bool]$_['passwordNeverExpires'])
            @($entry.servicePrincipalName | Sort-Object) | Should -Be @($_['servicePrincipalNames'] | Sort-Object)

            $seededDays = $_['lastLogonDaysAgo']
            if ($null -ne $seededDays) {
                $lastLogon = [datetime]::FromFileTimeUtc([long]$entry.lastLogonTimestamp[0])
                $daysAgo = ([datetime]::UtcNow - $lastLogon).TotalDays
                $daysAgo | Should -BeGreaterThan ($seededDays - 1)
                $daysAgo | Should -BeLessThan ($seededDays + 1)
            }

            $primary = $account[($_['primaryGroup'] ?? 'Domain Users')]
            $entry.primaryGroupID | Should -Be $primary.primaryGroupToken[0]
            $primary.member | Should -Not -Contain $entry.DistinguishedName -Because 'a primary group is not in the member list'
        }

        It 'group <name> has the members the manifest lists' -ForEach $seed.groups {
            $entry = $account[$name]
            $entry | Should -Not -BeNullOrEmpty
            $members = @($entry.member | ForEach-Object { $nameOf[$_] -replace '\$$' } | Sort-Object)
            if ($_['builtIn']) {
                # A built-in group keeps what it had (Administrator); the lab only adds.
                $_['members'] | Should -BeIn $members
            } else {
                $entry.DistinguishedName | Should -Be "CN=$name,$($_['ou']),$($lab.baseDn)"
                $members | Should -Be @($_['members'] | Sort-Object)
            }
        }

        It 'computer <name> is where the manifest says, with delegation as it says' -ForEach $seed.computers {
            $entry = $account["$name$"]
            $entry | Should -Not -BeNullOrEmpty
            $entry.DistinguishedName | Should -Be "CN=$name,$ou,$($lab.baseDn)"
            $uac = [int]$entry.userAccountControl[0]
            $uac -band $flags.Disabled | Should -Be 0
            [bool]($uac -band $flags.TrustedForDelegation) | Should -Be $trustedForDelegation
        }
    }

    # Get-WinOpsAuditAccount over the whole domain, built-in objects included, as the reader
    # account. Every finding must be one the manifest expects: one more is a false positive.
    Context 'Audit (@lab.audit)' {
        BeforeAll {
            $audit = @{
                Server                      = $lab.server
                Port                        = $lab.ldapsPort
                Credential                  = $reader
                TrustedCertificateDirectory = $caDirectory
            }
            $findings = @(Get-WinOpsAuditAccount @audit -ErrorAction Stop)
            # "name rule", the way the manifest lists them: a computer without its final $.
            $found = @($findings | ForEach-Object { "$($_.Identity -replace '\$$') $($_.Rule)" } | Sort-Object -Unique)

            # The accounts the server's own in-chain search puts in a privileged group. It
            # follows nested groups but not primary groups.
            $privilegedGroups = 'Administrators', 'Domain Admins', 'Enterprise Admins', 'Schema Admins',
            'Account Operators', 'Server Operators', 'Print Operators', 'Backup Operators'
            $inChain = @(foreach ($name in $privilegedGroups) {
                    $dn = $account[$name].DistinguishedName
                    # ForEach-Object: a group with nobody in it gives nothing, not an entry.
                    Find-LabEntry -Filter "(&(objectClass=user)(memberOf:1.2.840.113556.1.4.1941:=$dn))" -Property sAMAccountName | ForEach-Object { $_.sAMAccountName }
                }) | Sort-Object -Unique
        }

        It 'finds exactly what the manifest expects, and nothing else' {
            $expected = @(foreach ($object in $objects) {
                    foreach ($rule in $object['expect']) { "$($object['name']) $rule" }
                }) | Sort-Object -Unique
            $found | Should -Be $expected
        }

        It 'finds <Name> (<Rule>)' -ForEach $sown {
            $found | Should -Contain "$Name $Rule"
        }

        It 'does not report <Name>, the healthy twin of <Sick> (<Rules>)' -ForEach $twins {
            $found | Where-Object { $_ -like "$Name *" } | Should -BeNullOrEmpty
        }

        It 'gives the path through the nested groups (@ad-003)' {
            $nora = $findings | Where-Object { $_.Identity -eq 'nora.nested' }
            $nora.Evidence.Group | Should -Be 'Domain Admins'
            $nora.Evidence.Path | Should -Be 'Lab-Helpdesk-Leads > Lab-IT-Admins > Domain Admins'
            $nora.Evidence.Via | Should -Be 'Member'
        }

        It 'finds the domain admin through the primary group, whom the in-chain search of the server misses (@ad-003)' {
            $paul = $findings | Where-Object { $_.Identity -eq 'paul.primary' }
            $paul.Evidence.Group | Should -Be 'Domain Admins'
            $paul.Evidence.Via | Should -Be 'PrimaryGroup'
            $inChain | Should -Not -Contain 'paul.primary'
        }

        It 'finds every account the in-chain search of the server finds, and only adds the primary group (@ad-003)' {
            $reported = @($findings | Where-Object Rule -EQ 'AD-003' | ForEach-Object Identity | Sort-Object -Unique)
            $inChain | Should -Not -BeNullOrEmpty
            $inChain | Should -BeIn $reported
            $reported | Where-Object { $_ -notin $inChain } | Should -Be 'paul.primary'
        }

        It 'reports the built-in Administrator once for each privileged group it is in (@ad-003)' {
            $administrator = @($findings | Where-Object { $_.Identity -eq 'Administrator' })
            $administrator.Evidence.Group | Should -Be 'Administrators', 'Domain Admins', 'Enterprise Admins', 'Schema Admins'
            $administrator.Evidence.Via | Sort-Object -Unique | Should -Be 'Member'
        }

        It 'reads the dates of the lab as they were sown (@ad-001)' {
            $oscar = $findings | Where-Object { $_.Identity -eq 'oscar.old' }
            $oscar.Evidence.DaysUnused | Should -BeIn 399, 400
            $oscar.Evidence.NeverSignedIn | Should -BeFalse
        }
    }
}
