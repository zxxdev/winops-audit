function Get-WinOpsAuditAccount {
    # The help is written in docs/commands/WinOpsAudit/Get-WinOpsAuditAccount.md and built into
    # WinOpsAudit-help.xml by ./build.ps1 -Task Help.
    # .ExternalHelp WinOpsAudit-help.xml
    [CmdletBinding(HelpUri = 'https://github.com/zxxdev/winops-audit/blob/main/docs/commands/WinOpsAudit/Get-WinOpsAuditAccount.md')]
    [OutputType('WinOpsAudit.AccountFinding')]
    param(
        [Parameter(Mandatory, Position = 0)]
        [ValidateNotNullOrEmpty()]
        [string] $Server,

        [ValidateRange(1, 65535)]
        [int] $Port = 636,

        [pscredential] $Credential,

        [ValidateNotNullOrEmpty()]
        [string] $TrustedCertificateDirectory,

        [ValidateSet('AD-001', 'AD-002', 'AD-003', 'AD-004')]
        [string[]] $Rule = @('AD-001', 'AD-002', 'AD-003', 'AD-004'),

        [ValidateRange(1, 36500)]
        [int] $InactiveDays = 90,

        [switch] $IncludeDisabled
    )

    if ($Rule -contains 'AD-001' -and $InactiveDays -lt 15) {
        Write-Warning "InactiveDays is ${InactiveDays}: lastLogonTimestamp can be up to 14 days behind, so accounts used in the last 14 days may be reported as unused."
    }

    $severity = @{}
    foreach ($catalogRule in Get-RuleData) {
        $severity[$catalogRule.Id] = $catalogRule.Severity
    }
    $data = Get-DirectoryData
    $bit = $data.BitAndRule
    $flags = $data.AccountFlags

    $connect = @{ Server = $Server; Port = $Port }
    if ($Credential) {
        $connect.Credential = $Credential
    }
    if ($TrustedCertificateDirectory) {
        $connect.TrustedCertificateDirectory = $TrustedCertificateDirectory
    }
    try {
        $connection = Connect-LdapDirectory @connect -ErrorAction Stop
    } catch {
        # Nothing can be audited without the directory: stop, and say why.
        $exception = [System.InvalidOperationException]::new(
            "Cannot read the directory on ${Server}: $($_.Exception.GetBaseException().Message)", $_.Exception)
        $record = [System.Management.Automation.ErrorRecord]::new(
            $exception, 'DirectoryUnavailable', [System.Management.Automation.ErrorCategory]::ConnectionError, $Server)
        $PSCmdlet.ThrowTerminatingError($record)
    }

    try {
        # Which domain the server holds, and its SID: the privileged groups of the domain are
        # found by it (Domain Admins is <domain SID>-512).
        $root = Search-LdapDirectory -Connection $connection -SearchBase '' -Scope Base -Filter '(objectClass=*)' -Property defaultNamingContext
        $domainDn = @($root.defaultNamingContext)[0]
        $domainHead = Search-LdapDirectory -Connection $connection -SearchBase $domainDn -Scope Base -Filter '(objectClass=*)' -Property objectSid
        $domainSid = @($domainHead.objectSid)[0]
        if (-not $domainDn -or -not $domainSid) {
            # Without the domain every search below would come back empty, and that must never
            # look like "no findings".
            $exception = [System.InvalidOperationException]::new(
                "Cannot read the domain on ${Server}: it did not give the name and SID of a domain. Is it an Active Directory domain controller?")
            $record = [System.Management.Automation.ErrorRecord]::new(
                $exception, 'DomainUnreadable', [System.Management.Automation.ErrorCategory]::ReadError, $Server)
            $PSCmdlet.ThrowTerminatingError($record)
        }
        $domainName = (@($domainDn -split ',' | Where-Object { $_ -match '^DC=' }) -replace '^DC=') -join '.'
        $now = Get-CurrentTime

        # Filters on the server: only the accounts a rule may report come over the network.
        # The rule functions judge every account again: they are the ones the tests check.
        $person = '(objectCategory=person)(objectClass=user)'
        $enabled = if ($IncludeDisabled) { '' } else { "(!(userAccountControl:${bit}:=$($flags.AccountDisable)))" }
        $search = @{ Connection = $connection; SearchBase = $domainDn }
        $accountProperties = 'sAMAccountName', 'objectSid', 'objectClass', 'userAccountControl'

        foreach ($id in 'AD-001', 'AD-002', 'AD-003', 'AD-004' | Where-Object { $_ -in $Rule }) {
            try {
                $findings = switch ($id) {
                    'AD-001' {
                        $cutoff = $now.ToUniversalTime().AddDays(-$InactiveDays).ToFileTimeUtc()
                        $filter = "(&$person$enabled(|(!(lastLogonTimestamp=*))(lastLogonTimestamp<=$cutoff)))"
                        $accounts = @(Search-LdapDirectory @search -Filter $filter -Property ($accountProperties + 'lastLogonTimestamp', 'whenCreated'))
                        Get-InactiveAccountFinding -Account $accounts -Now $now -InactiveDays $InactiveDays -IncludeDisabled:$IncludeDisabled
                    }
                    'AD-002' {
                        $filter = "(&$person$enabled(userAccountControl:${bit}:=$($flags.DontExpirePassword)))"
                        $accounts = @(Search-LdapDirectory @search -Filter $filter -Property ($accountProperties + 'servicePrincipalName', 'pwdLastSet'))
                        Get-PasswordNeverExpiresFinding -Account $accounts -Now $now -IncludeDisabled:$IncludeDisabled
                    }
                    'AD-003' {
                        $sids = foreach ($group in $data.PrivilegedGroups) {
                            if ($group.Sid) { $group.Sid } else { "$domainSid-$($group.Rid)" }
                        }
                        $anySid = -join ($sids | ForEach-Object { "(objectSid=$(ConvertTo-LdapFilterValue -Sid $_))" })
                        $found = @(Search-LdapDirectory @search -Filter "(&(objectClass=group)(|$anySid))" -Property sAMAccountName, objectSid)
                        # A group every domain has, and not found: the account cannot read it, or
                        # the server is not a domain controller. Say so: no group is not no members.
                        $foundSids = @($found | ForEach-Object { @($_.objectSid)[0] })
                        $missing = @(for ($i = 0; $i -lt $sids.Count; $i++) {
                                $group = $data.PrivilegedGroups[$i]
                                if (-not $group.RootDomainOnly -and $sids[$i] -notin $foundSids) { $group.Name }
                            })
                        if ($missing) {
                            throw "the privileged groups $($missing -join ', ') cannot be read, and every domain has them."
                        }
                        # In the order of the data file, whatever order the server answered in.
                        $groups = @($found | Sort-Object -Property { [array]::IndexOf([string[]]$sids, @($_.objectSid)[0]) })
                        # $search and $accountProperties are read from here when the walk calls this
                        # block (PowerShell looks them up through the callers). GetNewClosure would
                        # bind it outside the module, where Search-LdapDirectory cannot be seen.
                        $getMember = {
                            param($Group)
                            $filter = "(memberOf=$(ConvertTo-LdapFilterValue -Text $Group.DistinguishedName))"
                            if ($Group.Sid -like 'S-1-5-21-*') {
                                $filter = "(|$filter(primaryGroupID=$($Group.Rid)))"
                            }
                            Search-LdapDirectory @search -Filter $filter -Property ($accountProperties + 'primaryGroupID')
                        }
                        Get-PrivilegedMemberFinding -PrivilegedGroup $groups -GetMember $getMember -IncludeDisabled:$IncludeDisabled
                    }
                    'AD-004' {
                        $filter = "(&(objectClass=user)$enabled(userAccountControl:${bit}:=$($flags.TrustedForDelegation))(!(userAccountControl:${bit}:=$($flags.ServerTrustAccount))))"
                        $accounts = @(Search-LdapDirectory @search -Filter $filter -Property $accountProperties)
                        Get-DelegationFinding -Account $accounts -IncludeDisabled:$IncludeDisabled
                    }
                }
            } catch {
                # One rule that cannot be checked does not stop the others, and says so: "could
                # not check" must never look like "no findings".
                $reason = $_.Exception.GetBaseException().Message
                Write-Error -Message "Could not check $id on ${Server}: $reason" -Category ReadError -ErrorId 'RuleFailed' -TargetObject $id
                continue
            }

            # By account name; for AD-003, in the order of the privileged groups within each.
            # Where-Object drops what a rule with no findings leaves: $null, which sent down a
            # pipeline is one object and would become an empty finding.
            foreach ($finding in $findings | Where-Object { $_ } | Sort-Object -Stable -Property { $_.Account.Name }) {
                [pscustomobject]@{
                    PSTypeName        = 'WinOpsAudit.AccountFinding'
                    Domain            = $domainName
                    Rule              = $finding.Rule
                    Severity          = $severity[$finding.Rule]
                    Identity          = $finding.Account.Name
                    ObjectClass       = $finding.Account.ObjectClass
                    Enabled           = $finding.Account.Enabled
                    DistinguishedName = $finding.Account.DistinguishedName
                    Detail            = $finding.Detail
                    Evidence          = $finding.Evidence
                    Server            = $Server
                    CheckedAt         = $now
                }
            }
        }
    } finally {
        $connection.Dispose()
    }
}
