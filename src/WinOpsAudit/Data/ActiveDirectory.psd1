@{
    # The numbers the Active Directory rules use, in one place, each with where it comes from.
    # Get-DirectoryData reads this file.

    # The bitwise AND matching rule of LDAP (LDAP_MATCHING_RULE_BIT_AND): a filter such as
    # (userAccountControl:1.2.840.113556.1.4.803:=2) matches when that bit is set.
    # https://learn.microsoft.com/en-us/windows/win32/adsi/search-filter-syntax
    BitAndRule         = '1.2.840.113556.1.4.803'

    # Flags of the userAccountControl attribute.
    # https://learn.microsoft.com/en-us/troubleshoot/windows-server/active-directory/useraccountcontrol-manipulate-account-properties
    AccountFlags       = @{
        AccountDisable       = 0x2
        DontExpirePassword   = 0x10000
        ServerTrustAccount   = 0x2000      # a domain controller
        TrustedForDelegation = 0x80000     # unconstrained delegation
    }

    # Accounts every domain has, by relative identifier (the last number of the SID): Guest
    # (501) and krbtgt (502), the account of the Kerberos ticket service. Nobody signs in with
    # them, so they are never reported as unused, whatever they are called.
    # https://learn.microsoft.com/en-us/windows-server/identity/ad-ds/manage/understand-security-identifiers
    BuiltInAccountRids = @(501, 502)

    # The privileged groups, by well-known SID, never by name: names change with the language of
    # the domain. Sid is the same in every domain; Rid goes after the SID of the domain audited.
    # Enterprise Admins and Schema Admins exist in the forest root domain only (RootDomainOnly);
    # every domain has the others, so not finding one of them is an error, not "no members". The
    # order is the order of the findings. Same source as above.
    PrivilegedGroups   = @(
        @{ Name = 'Administrators'; Sid = 'S-1-5-32-544' }
        @{ Name = 'Domain Admins'; Rid = 512 }
        @{ Name = 'Enterprise Admins'; Rid = 519; RootDomainOnly = $true }
        @{ Name = 'Schema Admins'; Rid = 518; RootDomainOnly = $true }
        @{ Name = 'Account Operators'; Sid = 'S-1-5-32-548' }
        @{ Name = 'Server Operators'; Sid = 'S-1-5-32-549' }
        @{ Name = 'Print Operators'; Sid = 'S-1-5-32-550' }
        @{ Name = 'Backup Operators'; Sid = 'S-1-5-32-551' }
    )
}
