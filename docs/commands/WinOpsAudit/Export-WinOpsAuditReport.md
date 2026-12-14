---
document type: cmdlet
external help file: WinOpsAudit-help.xml
HelpUri: https://github.com/zxxdev/winops-audit/blob/main/docs/commands/WinOpsAudit/Export-WinOpsAuditReport.md
Locale: en-US
Module Name: WinOpsAudit
ms.date: 12/14/2026
PlatyPS schema version: 2024-05-01
title: Export-WinOpsAuditReport
---

# Export-WinOpsAuditReport

## SYNOPSIS

Writes the results of WinOpsAudit cmdlets to a report file: HTML, CSV or JSON.

## SYNTAX

### __AllParameterSets

```
Export-WinOpsAuditReport [-Path] <string> -InputObject <psobject> [-Format <string>]
 [-Title <string>] [-Force] [-PassThru] [-WhatIf] [-Confirm] [<CommonParameters>]
```

## ALIASES

This cmdlet has no aliases.

## DESCRIPTION

Takes the objects of any WinOpsAudit cmdlet from the pipeline (findings, certificates, inventory, rules, or the changes from Compare-WinOpsAuditReport) and writes them to one file. The audit cmdlets only return objects; this is where they are formatted.

- **HTML**: one page for people to read. Totals at the top count the problems by severity or the changes by kind; a summary counts each kind of object when there is more than one, or when there are no totals; and each kind has its own table. The page is self-contained (nothing to load) and runs nothing: there is no script, its Content-Security-Policy allows only its own styles, and every value is encoded, so a name in the audited system that looks like HTML is shown as text. It follows the light or dark mode of the browser.
- **CSV**: one row per object and one column per property, for a spreadsheet. A CSV file holds one kind of object: a mix stops the cmdlet before it writes anything. Lists are joined with "; ", and anything nested, such as Evidence, is written as JSON in its cell. A value that starts with =, +, -, @ and is not a number gets a leading apostrophe, so a spreadsheet does not run it as a formula. The file starts with a byte order mark, so Excel reads it as UTF-8. With no objects there are no columns either: the file is empty and the cmdlet warns, while an HTML or JSON report says that nothing was found.
- **JSON**: every property of every object, nested evidence included, grouped by kind. This is the file to keep, and the one Compare-WinOpsAuditReport reads.

In every format, dates are written in UTC, so reports made in different time zones agree.

The format comes from the extension of the file (.html or .htm, .csv, .json), or from -Format. The file name, the folder and whether the file exists are checked before the first object arrives, so a mistake there does not waste a long audit. An existing file is replaced only with -Force, and in one step: the report is written first to a file of its own beside it (its name starts with a dot and ends in .tmp) and then moved over it, so a failure halfway leaves the old report as it was.

This is the only cmdlet of the module that writes anything, and it writes only the report file it is given.

## EXAMPLES

### Example 1: An HTML report of the certificates of this computer

```powershell
Get-WinOpsAuditCertificate | Export-WinOpsAuditReport -Path .\certificates.html
```

### Example 2: Several audits in one report

```powershell
& {
    Get-WinOpsAuditCertificate -ExpiringInDays 30
    Get-WinOpsAuditFolderPermission -Path 'D:\Shares'
} | Export-WinOpsAuditReport -Path .\audit.html -Title 'FS01, December'
```

The script block sends the objects of both audits down one pipeline; the report has a section for each.

### Example 3: The same audit as JSON, to compare next month

```powershell
$audit = Get-WinOpsAuditAccount -Server dc1.contoso.test
$audit | Export-WinOpsAuditReport -Path ".\accounts-$(Get-Date -Format yyyy-MM).json"
```

### Example 4: One CSV file per kind of object

```powershell
Get-WinOpsAuditInventory | Export-WinOpsAuditReport -Path .\inventory.csv
Get-WinOpsAuditSoftware | Export-WinOpsAuditReport -Path .\software.csv
```

## PARAMETERS

### -Confirm

Asks for confirmation before writing the file.

```yaml
Type: System.Management.Automation.SwitchParameter
DefaultValue: ''
SupportsWildcards: false
Aliases:
- cf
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

### -Force

Replaces the file if it already exists, in one step, so the old report is never left cut short. Without it, an existing file stops the cmdlet before anything is written.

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

### -Format

Html, Csv or Json. Needed only when the file name does not end in .html, .htm, .csv or .json; when given, it wins over the extension.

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
AcceptedValues:
- Html
- Csv
- Json
HelpMessage: ''
```

### -InputObject

The objects to write, usually from the pipeline: the output of a Get-WinOpsAudit* cmdlet or of Compare-WinOpsAuditReport. A list can be given too. An object of any other kind writes an error and is left out; the others are still written.

```yaml
Type: System.Management.Automation.PSObject
DefaultValue: ''
SupportsWildcards: false
Aliases: []
ParameterSets:
- Name: (All)
  Position: Named
  IsRequired: true
  ValueFromPipeline: true
  ValueFromPipelineByPropertyName: false
  ValueFromRemainingArguments: false
DontShow: false
AcceptedValues: []
HelpMessage: ''
```

### -PassThru

Returns the file that was written. By default the cmdlet returns nothing.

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

### -Path

The file to write. Its folder must exist. A relative path is taken from the current location.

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

### -Title

The title of the report: the heading of the HTML page and the title field of the JSON. The CSV has no place for it. The default is "WinOpsAudit report".

```yaml
Type: System.String
DefaultValue: WinOpsAudit report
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

### -WhatIf

Shows which file would be written, and with how many objects, without writing it.

```yaml
Type: System.Management.Automation.SwitchParameter
DefaultValue: ''
SupportsWildcards: false
Aliases:
- wi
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

### System.Management.Automation.PSObject

The objects of the WinOpsAudit cmdlets: WinOpsAudit.AccountFinding, WinOpsAudit.FolderPermissionFinding, WinOpsAudit.Certificate, WinOpsAudit.TlsCertificate, WinOpsAudit.Inventory, WinOpsAudit.Update, WinOpsAudit.Software, WinOpsAudit.Rule and WinOpsAudit.ReportChange.

## OUTPUTS

### System.IO.FileInfo

The file written, only with -PassThru.

## NOTES

The JSON report says what it is ("format": "WinOpsAudit.Report") and which version of the format ("version": 1), so a later WinOpsAudit can still read it, or refuse it clearly. The HTML tables show the main columns of each kind of object; the JSON and CSV reports keep every property. Why the audit cmdlets return objects and only this cmdlet formats them is explained in ADR 0007 of the project.

## RELATED LINKS

- [Compare-WinOpsAuditReport](Compare-WinOpsAuditReport.md)
- [ADR 0007: format only in the report layer](https://github.com/zxxdev/winops-audit/blob/main/docs/adr/0007-format-only-in-the-report-layer.md)
- [Project on GitHub](https://github.com/zxxdev/winops-audit)
