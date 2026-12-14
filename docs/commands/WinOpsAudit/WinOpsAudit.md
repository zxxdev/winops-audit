---
document type: module
Help Version: 0.1.0
HelpInfoUri: ''
Locale: en-US
Module Guid: f96ef356-b003-45ba-8187-0a3937b0a3b0
Module Name: WinOpsAudit
ms.date: 11/28/2026
PlatyPS schema version: 2024-05-01
title: WinOpsAudit Module
---

# WinOpsAudit Module

## Description

Read-only audits for Windows administrators: inventory, certificates, folder permissions and Active Directory, many computers at once over WinRM, with reports in HTML, CSV and JSON and a comparison of two runs. Returns objects; never changes what it audits.

## WinOpsAudit

### [Compare-WinOpsAuditReport](Compare-WinOpsAuditReport.md)

Compares two JSON reports of WinOpsAudit and returns what changed between the two runs.

### [Export-WinOpsAuditReport](Export-WinOpsAuditReport.md)

Writes the results of WinOpsAudit cmdlets to a report file: HTML, CSV or JSON.

### [Get-WinOpsAuditAccount](Get-WinOpsAuditAccount.md)

Audits the accounts of an Active Directory domain: unused accounts, passwords that never expire, members of the privileged groups and unconstrained delegation.

### [Get-WinOpsAuditCertificate](Get-WinOpsAuditCertificate.md)

Lists the certificates in the certificate stores of this computer, with when they expire and what is wrong with them.

### [Get-WinOpsAuditComputer](Get-WinOpsAuditComputer.md)

Audits many computers at once over WinRM, and says for each one whether it answered and why not.

### [Get-WinOpsAuditFolderPermission](Get-WinOpsAuditFolderPermission.md)

Audits the NTFS permissions of a folder and the folders inside it: broken inheritance, permissions given to users instead of groups, and full control where modify would do.

### [Get-WinOpsAuditInventory](Get-WinOpsAuditInventory.md)

Describes a computer: hardware, operating system, domain and installed updates.

### [Get-WinOpsAuditRule](Get-WinOpsAuditRule.md)

Lists the audit rules WinOpsAudit knows about.

### [Get-WinOpsAuditSoftware](Get-WinOpsAuditSoftware.md)

Lists the programs installed on this computer.

### [Get-WinOpsAuditTlsCertificate](Get-WinOpsAuditTlsCertificate.md)

Connects to TLS servers and audits the certificate each one presents, and the chain it sends with it.

### [Get-WinOpsAuditUpdate](Get-WinOpsAuditUpdate.md)

Lists the updates installed on a computer.
