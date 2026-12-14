---
document type: cmdlet
external help file: WinOpsAudit-help.xml
HelpUri: https://github.com/zxxdev/winops-audit/blob/main/docs/commands/WinOpsAudit/Compare-WinOpsAuditReport.md
Locale: en-US
Module Name: WinOpsAudit
ms.date: 12/14/2026
PlatyPS schema version: 2024-05-01
title: Compare-WinOpsAuditReport
---

# Compare-WinOpsAuditReport

## SYNOPSIS

Compares two JSON reports of WinOpsAudit and returns what changed between the two runs.

## SYNTAX

### __AllParameterSets

```
Compare-WinOpsAuditReport [-ReferencePath] <string> [-DifferencePath] <string> [<CommonParameters>]
```

## ALIASES

This cmdlet has no aliases.

## DESCRIPTION

Reads two reports written by Export-WinOpsAuditReport in JSON, an older one (-ReferencePath) and a newer one (-DifferencePath), and returns one object per difference:

- **Added**: in the newer run only. A new finding, a new certificate, a program installed since.
- **Removed**: in the older run only. A finding that is gone (because it was fixed, or because its object was deleted or could not be read), a certificate that was taken out.
- **Changed**: in both, with different values. Changes lists each property, with its value before and after; a property inside the evidence is named with a dot (Evidence.Via).

Each kind of object is matched by what identifies it: a certificate in a store by computer, store and thumbprint; the certificate of a TLS server by server and port; a folder finding by computer, path, rule, SID and what it applies to; an Active Directory finding by domain, rule, distinguished name and, for AD-003, the SID of the privileged group; software by computer, scope, architecture and uninstall key. When two objects share a key, they are matched in order, and the second is named "(#2)": if the first of them goes, the second is matched with it, and the difference shows as a change of the first and the removal of the second.

What changes by itself from one run to the next is not a change: the time of the check, the server it was asked, the days left or unused, and the Detail text, which is written from the other properties.

Nothing is changed: the two files are only read. The changes are objects like any other, so they can be filtered, or written to a report of their own with Export-WinOpsAuditReport.

## EXAMPLES

### Example 1: What changed in the folder permissions since last month

```powershell
Compare-WinOpsAuditReport -ReferencePath .\shares-2026-11.json -DifferencePath .\shares-2026-12.json
```

### Example 2: Only the new findings

```powershell
Compare-WinOpsAuditReport .\accounts-2026-11.json .\accounts-2026-12.json |
    Where-Object Change -eq 'Added'
```

### Example 3: A report of what changed, to send

```powershell
Compare-WinOpsAuditReport .\before.json .\after.json |
    Export-WinOpsAuditReport -Path .\changes.html -Title 'What changed this month'
```

### Example 4: Each property that changed, one per line

```powershell
Compare-WinOpsAuditReport .\before.json .\after.json |
    Where-Object Change -eq 'Changed' |
    ForEach-Object { foreach ($c in $_.Changes) { [pscustomobject]@{ Key = $_.Key; Property = $c.Property; Before = $c.Before; After = $c.After } } }
```

## PARAMETERS

### -DifferencePath

The newer JSON report: what the older one is compared with.

```yaml
Type: System.String
DefaultValue: ''
SupportsWildcards: false
Aliases: []
ParameterSets:
- Name: (All)
  Position: 1
  IsRequired: true
  ValueFromPipeline: false
  ValueFromPipelineByPropertyName: false
  ValueFromRemainingArguments: false
DontShow: false
AcceptedValues: []
HelpMessage: ''
```

### -ReferencePath

The older JSON report: what the run is compared against.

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

### CommonParameters

This cmdlet supports the common parameters: -Debug, -ErrorAction, -ErrorVariable,
-InformationAction, -InformationVariable, -OutBuffer, -OutVariable, -PipelineVariable,
-ProgressAction, -Verbose, -WarningAction, and -WarningVariable. For more information, see
[about_CommonParameters](https://go.microsoft.com/fwlink/?LinkID=113216).

## INPUTS

### None

This cmdlet takes no input from the pipeline.

## OUTPUTS

### WinOpsAudit.ReportChange

One object per difference, with the properties Change (Added, Removed or Changed), Type (the kind of object, such as WinOpsAudit.Certificate), Section (its name in a report), Key, Name (what a person knows it by: the account, the path, the subject), Rule and Severity (when the object has them), Summary, Changes (Property, Before and After, for a change), Item (the object as the newer report has it, or the older one if it was removed), ReferenceCreatedAt and DifferenceCreatedAt. The default table shows Change, Section, Name and Summary. Two reports with the same content return nothing.

## NOTES

A file that does not exist, is not valid JSON, is not a WinOpsAudit report, or comes from a newer version of the format stops the cmdlet with an error that says which. Compare reports made by the same commands: a kind of object that is in one report only writes a warning, and all of its objects are shown as added or removed. A section of a kind this version does not know writes a warning and is left out. The keys and the properties that are not changes are listed in Data/Reports.psd1 inside the module, and explained in ADR 0007 of the project.

## RELATED LINKS

- [Export-WinOpsAuditReport](Export-WinOpsAuditReport.md)
- [ADR 0007: format only in the report layer](https://github.com/zxxdev/winops-audit/blob/main/docs/adr/0007-format-only-in-the-report-layer.md)
- [Project on GitHub](https://github.com/zxxdev/winops-audit)
