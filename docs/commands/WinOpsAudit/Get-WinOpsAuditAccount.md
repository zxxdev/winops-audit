---
document type: cmdlet
external help file: WinOpsAudit-help.xml
HelpUri: https://github.com/zxxdev/winops-audit/blob/main/docs/commands/WinOpsAudit/Get-WinOpsAuditAccount.md
Locale: en-US
Module Name: WinOpsAudit
ms.date: 12/06/2026
PlatyPS schema version: 2024-05-01
title: Get-WinOpsAuditAccount
---

# Get-WinOpsAuditAccount

## SYNOPSIS

Audits the accounts of an Active Directory domain: unused accounts, passwords that never expire, members of the privileged groups and unconstrained delegation.

## SYNTAX

### __AllParameterSets

```
Get-WinOpsAuditAccount [-Server] <string> [-Port <int>] [-Credential <pscredential>]
 [-TrustedCertificateDirectory <string>] [-Rule <string[]>] [-InactiveDays <int>]
 [-IncludeDisabled] [<CommonParameters>]
```

## ALIASES

This cmdlet has no aliases.

## DESCRIPTION

Connects to a domain controller over LDAPS, reads the domain it holds and returns one object per finding. Accounts with nothing to report return nothing. Four rules are checked, all of them unless Rule says otherwise:

- AD-001: a person's account that has not been used for InactiveDays days (90 unless told otherwise). The date read is lastLogonTimestamp, the last sign-in the domain controllers copy to each other. It can be up to 14 days behind, so a threshold under 15 days writes a warning. An account that never signed in is reported once it was created that long ago, or when the date it was created cannot be read. Computer accounts are not checked.
- AD-002: the password of a person's account is set never to expire. An account with a service principal name (SPN) is taken for a service account and is not reported: whatever runs as it would stop if its password expired.
- AD-003: an account in one of the privileged groups: Administrators, Domain Admins, Enterprise Admins, Schema Admins, Account Operators, Server Operators, Print Operators and Backup Operators. The groups are found by their SID, never by their name, which changes with the language of Windows. Groups inside groups are followed, and so is the primary group, which does not list its members: a user whose primary group is Domain Admins is in it without being in its member list. Each finding shows how the account gets there by the shortest path, such as "Lab-Helpdesk-Leads > Lab-IT-Admins > Domain Admins": that is what has to change to take the privilege away. There is one finding per account and privileged group. A privileged group inside another one (Domain Admins is in Administrators) is not walked into: its members are reported once, at that group. A privileged group that every domain has, and that cannot be read, makes the rule fail with an error instead of reporting no members.
- AD-004: an account, user or computer, trusted for unconstrained delegation: it keeps the Kerberos ticket of whoever connects to it, and can use it to reach any other service as them. Domain controllers always have it and are not reported.

Disabled accounts are left out unless IncludeDisabled is given. The built-in Guest and krbtgt accounts, found by their SID and not by their name, are never reported by AD-001 or AD-002: nobody signs in with them.

The domain controller does the filtering, so only the accounts a rule may report come over the network, and the command judges each one again before reporting it. The findings come out rule by rule, and by account name within each rule.

The connection is always LDAPS, and the certificate of the domain controller is always checked. Without Credential, the command signs in as the user running it, with Kerberos or NTLM. With the default permissions of a domain, any account of the domain can read everything these rules need: no administrator is needed.

If the domain controller cannot be reached, the sign-in fails, or the server does not say which domain it holds, the command stops with an error. If one rule cannot be checked, an error names the rule and the server, and the other rules are still checked: a rule that could not be checked never looks like a rule with no findings.

It runs on any system PowerShell 7 runs on. Nothing is changed.

## EXAMPLES

### Example 1: Audit a domain as the current user

```powershell
Get-WinOpsAuditAccount -Server dc01.contoso.test
```

### Example 2: Who holds a privileged group, and through which groups

```powershell
Get-WinOpsAuditAccount -Server dc01.contoso.test -Rule AD-003 |
    Select-Object Identity, @{ Name = 'Group'; Expression = { $_.Evidence.Group } }, @{ Name = 'Path'; Expression = { $_.Evidence.Path } }
```

### Example 3: Accounts unused for 180 days, to a CSV file

```powershell
Get-WinOpsAuditAccount -Server dc01.contoso.test -Rule AD-001 -InactiveDays 180 |
    Select-Object Identity, DistinguishedName, Detail |
    Export-Csv -Path .\unused-accounts.csv -NoTypeInformation
```

### Example 4: From Linux, with a reader account and a private CA

```powershell
$reader = Get-Credential -UserName 'audit.reader@contoso.test'
Get-WinOpsAuditAccount -Server dc01.contoso.test -Credential $reader -TrustedCertificateDirectory ./contoso-ca
```

The folder holds the certificate of the CA that signed the certificate of the domain controller, in PEM form, named as OpenSSL looks for it: its hash and .0 (the hash is what openssl x509 -hash -noout -in ca.pem prints).

## PARAMETERS

### -Credential

The account to sign in with, such as audit.reader@contoso.test. The password travels inside the TLS connection. Without it, the command signs in as the user running it, with Kerberos or NTLM.

```yaml
Type: System.Management.Automation.PSCredential
DefaultValue: ''
SupportsWildcards: false
Aliases: []
ParameterSets:
- Name: (All)
  Position: Named
  IsRequired: false
  ValueFromPipeline: false
  ValueFromPipelineByPropertyName: false
  ValueFromRemainingArguments: false
DontShow: false
AcceptedValues: []
HelpMessage: ''
```

### -IncludeDisabled

Also checks the disabled accounts. They cannot sign in, so they are left out unless asked for; but a disabled account that is still in a privileged group, or still trusted for delegation, has it all back the moment someone enables it.

```yaml
Type: System.Management.Automation.SwitchParameter
DefaultValue: 'False'
SupportsWildcards: false
Aliases: []
ParameterSets:
- Name: (All)
  Position: Named
  IsRequired: false
  ValueFromPipeline: false
  ValueFromPipelineByPropertyName: false
  ValueFromRemainingArguments: false
DontShow: false
AcceptedValues: []
HelpMessage: ''
```

### -InactiveDays

How many days without a sign-in make an account unused, for rule AD-001. 90 unless told otherwise, from 1 to 36500. lastLogonTimestamp can be up to 14 days behind, so under 15 days a warning says that accounts used recently may be reported.

```yaml
Type: System.Int32
DefaultValue: '90'
SupportsWildcards: false
Aliases: []
ParameterSets:
- Name: (All)
  Position: Named
  IsRequired: false
  ValueFromPipeline: false
  ValueFromPipelineByPropertyName: false
  ValueFromRemainingArguments: false
DontShow: false
AcceptedValues: []
HelpMessage: ''
```

### -Port

The LDAPS port of the domain controller. 636 unless told otherwise. Plain LDAP is not offered: the connection is always LDAPS.

```yaml
Type: System.Int32
DefaultValue: '636'
SupportsWildcards: false
Aliases: []
ParameterSets:
- Name: (All)
  Position: Named
  IsRequired: false
  ValueFromPipeline: false
  ValueFromPipelineByPropertyName: false
  ValueFromRemainingArguments: false
DontShow: false
AcceptedValues: []
HelpMessage: ''
```

### -Rule

The rules to check, by ID. All four unless told otherwise. Get-WinOpsAuditRule -Area ActiveDirectory describes them.

```yaml
Type: System.String[]
DefaultValue: '@(''AD-001'', ''AD-002'', ''AD-003'', ''AD-004'')'
SupportsWildcards: false
Aliases: []
ParameterSets:
- Name: (All)
  Position: Named
  IsRequired: false
  ValueFromPipeline: false
  ValueFromPipelineByPropertyName: false
  ValueFromRemainingArguments: false
DontShow: false
AcceptedValues:
- AD-001
- AD-002
- AD-003
- AD-004
HelpMessage: ''
```

### -Server

The domain controller to read, by its name. The name must be one its certificate carries, or the connection is refused. The domain audited is the one this domain controller holds.

```yaml
Type: System.String
DefaultValue: ''
SupportsWildcards: false
Aliases: []
ParameterSets:
- Name: (All)
  Position: 0
  IsRequired: true
  ValueFromPipeline: false
  ValueFromPipelineByPropertyName: false
  ValueFromRemainingArguments: false
DontShow: false
AcceptedValues: []
HelpMessage: ''
```

### -TrustedCertificateDirectory

On Linux and macOS, a folder with the certificate of the CA that signed the certificate of the domain controller, for a CA this system does not trust. For this connection, the certificates in the folder replace the ones the system trusts. On Windows the parameter stops with an error: trust the CA in the Windows certificate store instead.

```yaml
Type: System.String
DefaultValue: ''
SupportsWildcards: false
Aliases: []
ParameterSets:
- Name: (All)
  Position: Named
  IsRequired: false
  ValueFromPipeline: false
  ValueFromPipelineByPropertyName: false
  ValueFromRemainingArguments: false
DontShow: false
AcceptedValues: []
HelpMessage: ''
```

### CommonParameters

This cmdlet supports the common parameters: -Debug, -ErrorAction, -ErrorVariable,
-InformationAction, -InformationVariable, -OutBuffer, -OutVariable, -PipelineVariable,
-ProgressAction, -Verbose, -WarningAction, and -WarningVariable. For more information, see
[about_CommonParameters](https://go.microsoft.com/fwlink/?LinkID=113216).

## INPUTS

### None

This cmdlet takes no input from the pipeline.

## OUTPUTS

### WinOpsAudit.AccountFinding

One object per finding, with the properties Domain, Rule, Severity, Identity (the account name), ObjectClass (User or Computer), Enabled, DistinguishedName, Detail, Evidence, Server and CheckedAt. Evidence holds what the rule read: for AD-001, NeverSignedIn, LastLogonTimestamp, WhenCreated, DaysUnused and InactiveDays; for AD-002, UserAccountControl, HasServicePrincipalName, PasswordLastSet and PasswordAgeDays; for AD-003, Group, GroupSid, Path and Via (Member, or PrimaryGroup); for AD-004, Delegation and UserAccountControl. The default table shows Rule, Severity, Identity and Detail.

## NOTES

Only the domain the server holds is read: members of a privileged group that live in another domain or forest are not reported, and in a domain that is not the root of its forest, Enterprise Admins and Schema Admins are not there to be read. Not checked yet: computer accounts no longer in use, constrained delegation with protocol transition, and resource-based constrained delegation. Why AD-003 walks down from each group, instead of asking the server for its nested members, is explained in ADR 0006 of the project. These are audit rules AD-001, AD-002, AD-003 and AD-004.

## RELATED LINKS

- [Get-WinOpsAuditRule](Get-WinOpsAuditRule.md)
- [ADR 0006: walk the privileged groups down, primary groups included](https://github.com/zxxdev/winops-audit/blob/main/docs/adr/0006-privileged-groups-walked-down.md)
- [Project on GitHub](https://github.com/zxxdev/winops-audit)
