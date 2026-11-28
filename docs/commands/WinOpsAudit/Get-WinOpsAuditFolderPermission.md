---
document type: cmdlet
external help file: WinOpsAudit-help.xml
HelpUri: https://github.com/zxxdev/winops-audit/blob/main/docs/commands/WinOpsAudit/Get-WinOpsAuditFolderPermission.md
Locale: en-US
Module Name: WinOpsAudit
ms.date: 11/28/2026
PlatyPS schema version: 2024-05-01
title: Get-WinOpsAuditFolderPermission
---

# Get-WinOpsAuditFolderPermission

## SYNOPSIS

Audits the NTFS permissions of a folder and the folders inside it: broken inheritance, permissions given to users instead of groups, and full control where modify would do.

## SYNTAX

### __AllParameterSets

```
Get-WinOpsAuditFolderPermission [-Path] <string[]> [-Depth <int>] [-AllowedFullControl <string[]>]
 [<CommonParameters>]
```

## ALIASES

This cmdlet has no aliases.

## DESCRIPTION

Walks the folder given and every folder inside it, reads the permissions (the access list) of each one and returns one object per problem found. Folders with nothing to report return nothing. Files are not read: permissions are usually set on folders, and a share can hold millions of files.

Three rules are checked:

- ACL-001: the folder does not inherit the permissions of its parent, so a change made above no longer reaches it. Not reported for the folder given in Path, where a share usually starts its own permissions on purpose.
- ACL-002: a permission set on the folder by hand (not inherited) gives access to a user account instead of a group. When the person leaves, the entry stays, and nobody knows who has access to what.
- ACL-003: a permission set by hand lets an identity change the permissions or take ownership, which is what full control adds to modify. The identities allowed are BUILTIN\Administrators, SYSTEM, CREATOR OWNER, NT SERVICE\TrustedInstaller and the Domain Admins group of any domain, plus the ones given in AllowedFullControl.

An inherited permission is reported once, on the folder where it was set, not on every folder below it. On the folder given in Path, the place where an inherited permission was set is outside the audit, so the inherited permissions are checked there too, and the finding says so. Deny entries take access away, so no rule is about them. Generic rights, such as "generic all", count as the file rights they stand for, and a permission that only applies to what is inside a folder says so in AppliesTo.

Identities are compared by their SID, never by their name: names change with the language of Windows. Each SID is looked up once per run, on the computer running the command. A SID that Windows cannot look up, such as the one of a deleted account, is shown as it is, with the account type Unknown, and never taken for a user.

Junctions, symbolic links and other reparse points (such as DFS links or OneDrive folders) are not followed: they can lead out of the folder given or into a loop. A warning names each one, so a folder left out never looks like a folder with no findings. Folder names that end in a space or a dot are read as they are.

A folder whose permissions cannot be read, or that cannot be listed, does not stop the audit: an error says which folder and why, and the other folders are still audited. Folders are walked depth first, in name order, and the findings come out as they are found.

It only runs on Windows. Nothing is changed.

## EXAMPLES

### Example 1: Audit a share

```powershell
Get-WinOpsAuditFolderPermission -Path D:\Shares\Finance
```

### Example 2: Only the first two levels, the findings of one rule

```powershell
Get-WinOpsAuditFolderPermission -Path D:\Shares -Depth 2 | Where-Object Rule -EQ 'ACL-002' | Select-Object Path, Identity, Rights
```

### Example 3: Allow another group to have full control, and keep the folders that could not be read

```powershell
Get-WinOpsAuditFolderPermission -Path '\\fs01\Projects' -AllowedFullControl 'CONTOSO\File Server Admins' -ErrorVariable unread | Export-Csv findings.csv
$unread.TargetObject
```

The findings go to a CSV file. The folders that could not be read or listed are left in the variable unread.

### Example 4: Several folders from the pipeline

```powershell
Get-ChildItem -Path D:\Shares -Directory | Get-WinOpsAuditFolderPermission -Depth 0
```

Checks only the top folder of each share, the inherited permissions included.

## PARAMETERS

### -AllowedFullControl

Other identities that may have full control without a finding of rule ACL-003, by account name (CONTOSO\File Server Admins) or by SID (S-1-5-21-...). They are added to the ones allowed by default. A name that Windows does not know stops the command before anything is read. A SID works on a Windows in any language; a name must be written in the language of the computer, as BUILTIN\Administradores on a Spanish Windows.

```yaml
Type: System.String[]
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

### -Depth

How many levels of folders to go down below the folder given. 0 audits only the folder given; without this parameter the whole tree is audited.

```yaml
Type: System.Int32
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

### -Path

One or more folders to audit, local (D:\Shares) or on a share (\\fs01\Finance). The path is taken literally: brackets, which are common in folder names, are not wildcards. Takes folders from the pipeline, as text or as the objects Get-Item and Get-ChildItem return.

```yaml
Type: System.String[]
DefaultValue: ''
SupportsWildcards: false
Aliases:
- FullName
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

### CommonParameters

This cmdlet supports the common parameters: -Debug, -ErrorAction, -ErrorVariable,
-InformationAction, -InformationVariable, -OutBuffer, -OutVariable, -PipelineVariable,
-ProgressAction, -Verbose, -WarningAction, and -WarningVariable. For more information, see
[about_CommonParameters](https://go.microsoft.com/fwlink/?LinkID=113216).

## INPUTS

### System.String

The folders to audit, as text or as a property named FullName.

## OUTPUTS

### WinOpsAudit.FolderPermissionFinding

One object per problem, with the properties ComputerName, Path, Rule (ACL-001, ACL-002 or ACL-003), Severity, Identity (the account name, or the SID when Windows cannot look it up), Sid, AccountType (User, Group, WellKnown, Computer, Unknown or Other), Rights (as the Security tab names them, such as FullControl or Modify), IsInherited, AppliesTo (This folder, subfolders and files; Subfolders and files only...) and Detail. For ACL-001 the properties about an identity are empty. The default table shows Rule, Identity, Rights and Path.

## NOTES

It reads only the access list of each folder: not the owner, and not the audit list, which would need a privilege. The account running it needs to be able to read the permissions of the folders and to list them; a backup operator or an administrator usually can. The permissions of the share itself, which also limit access over the network, are not read. Accounts are looked up on the computer running the command: on a path of another server (\\fs01\Finance), the local accounts of that server come out as Unknown, so ACL-002 does not see them; domain accounts are found as usual. These are audit rules ACL-001, ACL-002 and ACL-003.

## RELATED LINKS

- [Get-WinOpsAuditRule](Get-WinOpsAuditRule.md)
- [Project on GitHub](https://github.com/zxxdev/winops-audit)
