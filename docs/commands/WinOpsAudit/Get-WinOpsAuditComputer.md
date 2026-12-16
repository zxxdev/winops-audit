---
document type: cmdlet
external help file: WinOpsAudit-help.xml
HelpUri: https://github.com/zxxdev/winops-audit/blob/main/docs/commands/WinOpsAudit/Get-WinOpsAuditComputer.md
Locale: en-US
Module Name: WinOpsAudit
ms.date: 12/14/2026
PlatyPS schema version: 2024-05-01
title: Get-WinOpsAuditComputer
---

# Get-WinOpsAuditComputer

## SYNOPSIS

Audits many computers at once over WinRM, and says for each one whether it answered and why not.

## SYNTAX

### Credential (Default)

```
Get-WinOpsAuditComputer [-ComputerName] <string[]> [-Credential <pscredential>]
 [-ThrottleLimit <int>] [-TimeoutSeconds <int>] [<CommonParameters>]
```

### Secret

```
Get-WinOpsAuditComputer [-ComputerName] <string[]> -SecretName <string> [-Vault <string>]
 [-ThrottleLimit <int>] [-TimeoutSeconds <int>] [<CommonParameters>]
```

## ALIASES

This cmdlet has no aliases.

## DESCRIPTION

Connects to each computer over WinRM with CIM and reads the same inventory as Get-WinOpsAuditInventory: hardware, operating system, domain and installed updates. Nothing has to be installed on the computers, only WinRM turned on, as it is on Windows Server by default.

Several computers are audited at the same time, never more than ThrottleLimit. Each one is one result: a computer that does not answer, refuses the credential, fails or takes longer than TimeoutSeconds is one row with its Status and the reason, and the others go on. Results come as each computer ends, not in the order given, so the first ones can be read while the slow ones are still running.

Status is one of:

- Ok: the inventory was read. Reason holds any error it wrote on the way, such as updates it could not read.
- NoResponse: the computer could not be reached: the name does not resolve, it is off, or WinRM does not listen there.
- AccessDenied: the computer answered and refused: wrong password, or an account without rights.
- TimedOut: no result within TimeoutSeconds. The computer is left behind and its place goes to the next one.
- Error: anything else, with the message in Reason. Outside a domain, a computer that is not in WinRM's TrustedHosts is one: WinRM refuses to send it a password, before looking up its name.

The credential can be given as a PSCredential, or read from a SecretManagement vault with SecretName, so that no password is written in a script. Without either, the current user's own logon is used, which is the usual way inside a domain. The password is never turned into text, nor written in the output, the verbose messages or the errors.

It only runs on Windows. Nothing is changed on any computer.

## EXAMPLES

### Example 1: A few servers, as the current user

```powershell
Get-WinOpsAuditComputer -ComputerName srv-file01, srv-sql01, srv-web01
```

### Example 2: Every server of an OU, 20 at a time, only the ones that failed

```powershell
Get-ADComputer -Filter * -SearchBase 'OU=Servers,DC=contoso,DC=test' |
    Get-WinOpsAuditComputer -ThrottleLimit 20 -TimeoutSeconds 30 |
    Where-Object Status -ne 'Ok'
```

The objects of Get-ADComputer have a DNSHostName property, the full name, which is taken before their short Name: Kerberos needs the full one.

### Example 3: The credential from a vault

```powershell
Get-Content .\servers.txt | Get-WinOpsAuditComputer -SecretName 'audit-reader' -Vault 'AuditVault'
```

The secret has to be a credential: a user name and a password together, stored once with `Set-Secret -Name 'audit-reader' -Vault 'AuditVault' -Secret (Get-Credential)`. This needs the Microsoft.PowerShell.SecretManagement module and a vault, such as Microsoft.PowerShell.SecretStore.

### Example 4: A report of the fleet

```powershell
$audit = Get-WinOpsAuditComputer -ComputerName (Get-Content .\servers.txt)
$audit | Export-WinOpsAuditReport -Path .\computers.html
$audit.Inventory | Export-WinOpsAuditReport -Path .\inventory.csv
```

The first report has one row per computer with its status; the second, the inventory of the ones that answered.

## PARAMETERS

### -ComputerName

One or more computers, by name or IP address. Each one is audited once, however many times it comes. Takes names from the pipeline, as text or as a property named ComputerName, DNSHostName, Name or CN, the first of them the object has.

```yaml
Type: System.String[]
DefaultValue: ''
SupportsWildcards: false
Aliases:
- DNSHostName
- Name
- CN
ParameterSets:
- Name: (All)
  Position: 0
  IsRequired: true
  ValueFromPipeline: true
  ValueFromPipelineByPropertyName: true
  ValueFromRemainingArguments: false
DontShow: false
AcceptedValues: []
HelpMessage: ''
```

### -Credential

The account to connect as, for every computer. Without it, the current user's own logon is used. Outside a domain, WinRM only sends a password to the computers listed in its TrustedHosts setting.

```yaml
Type: System.Management.Automation.PSCredential
DefaultValue: ''
SupportsWildcards: false
Aliases: []
ParameterSets:
- Name: Credential
  Position: Named
  IsRequired: false
  ValueFromPipeline: false
  ValueFromPipelineByPropertyName: false
  ValueFromRemainingArguments: false
DontShow: false
AcceptedValues: []
HelpMessage: ''
```

### -SecretName

The name of a secret in a SecretManagement vault that holds the credential to connect as. It is read once, before any computer is reached: if it cannot be read, or it is not a credential, the cmdlet stops with an error and audits nothing.

```yaml
Type: System.String
DefaultValue: ''
SupportsWildcards: false
Aliases: []
ParameterSets:
- Name: Secret
  Position: Named
  IsRequired: true
  ValueFromPipeline: false
  ValueFromPipelineByPropertyName: false
  ValueFromRemainingArguments: false
DontShow: false
AcceptedValues: []
HelpMessage: ''
```

### -ThrottleLimit

How many computers are audited at the same time, from 1 to 64. 8 unless told otherwise. A computer waiting its turn has not been reached yet.

```yaml
Type: System.Int32
DefaultValue: '8'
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

### -TimeoutSeconds

How long each computer has, from 1 to 3600 seconds, counted from when its turn starts. 60 unless told otherwise. A computer that takes longer is TimedOut, and the next one takes its place. The same time is given to WinRM for each operation.

```yaml
Type: System.Int32
DefaultValue: '60'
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

### -Vault

The vault that holds the secret. Without it, SecretManagement looks in every registered vault, the default one first.

```yaml
Type: System.String
DefaultValue: ''
SupportsWildcards: false
Aliases: []
ParameterSets:
- Name: Secret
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

### System.String

The names of the computers, as text or as a property named ComputerName, DNSHostName, Name or CN.

## OUTPUTS

### WinOpsAudit.ComputerAudit

One object per computer, with the properties ComputerName (as it was given), Status, Reason, CheckedAt (when its turn started, in UTC), Duration and Inventory (the WinOpsAudit.Inventory object of Get-WinOpsAuditInventory, or empty when Status is not Ok). The default table shows ComputerName, Status, the seconds it took, the operating system and Reason.

## NOTES

Each computer is reached from this one only: the audit never hops from one server to another, so the credential is not needed beyond the computer it is sent to. The work runs in a pool of runspaces of its own, so ThrottleLimit applies to this call alone. Why it works this way, and what it was tested against, is explained in ADR 0008 of the project. This is audit rule INV-001, on many computers.

## RELATED LINKS

- [Get-WinOpsAuditInventory](Get-WinOpsAuditInventory.md)
- [Export-WinOpsAuditReport](Export-WinOpsAuditReport.md)
- [ADR 0008: many computers at once, over WinRM](https://github.com/zxxdev/winops-audit/blob/main/docs/adr/0008-many-computers-over-winrm.md)
- [Project on GitHub](https://github.com/zxxdev/winops-audit)
