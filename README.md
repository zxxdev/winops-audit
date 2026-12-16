# WinOpsAudit

**Read-only audits for Windows administrators, as a PowerShell 7 module:** inventory, certificates
about to expire, folder permissions and Active Directory accounts, and the inventory of many
computers at once over WinRM. Every cmdlet returns objects you can filter, export and compare, and
nothing is ever changed.

[![CI](https://github.com/zxxdev/winops-audit/actions/workflows/ci.yml/badge.svg)](https://github.com/zxxdev/winops-audit/actions/workflows/ci.yml)
[![Progress](https://zxxdev.github.io/winops-audit/badge.svg)](https://zxxdev.github.io/winops-audit/)
[![Items done in the 7 days up to the last push](https://zxxdev.github.io/winops-audit/history-badge.svg)](https://zxxdev.github.io/winops-audit/history.html)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="https://zxxdev.github.io/winops-audit/screenshots/accounts-dark.png">
  <img src="https://zxxdev.github.io/winops-audit/screenshots/accounts-light.png" width="1024" alt="The HTML report of an Active Directory audit of the test lab: the number of findings by severity and a table with each finding's severity, rule, account and detail, such as an administrator who is a direct member of Domain Admins.">
</picture>

<sub>The HTML report of the [test lab](#the-test-lab)'s Active Directory, written by CI on every
push to `main` and pictured by Chrome with no window ([how](#progress-and-pictures-made-by-ci)).</sub>

> **Status: early.** The four areas work: the inventory, the certificates, the folder permissions
> and the Active Directory accounts, and their results can be written as reports and compared
> between two runs. The inventory can be read from many computers at once over WinRM, tested on
> CI's runner but not yet against a real fleet. Version 1.0 on the PowerShell Gallery comes next
> (see the [roadmap](#limitations-and-roadmap)).

## Contents

- [Why it exists](#why-it-exists)
- [What it does](#what-it-does)
- [Quick try](#quick-try)
- [How it works](#how-it-works)
- [The test lab](#the-test-lab)
- [Technical decisions](#technical-decisions)
- [Quality](#quality)
- [Development](#development)
- [Security and privacy](#security-and-privacy)
- [Limitations and roadmap](#limitations-and-roadmap)
- [License](#license)

## Why it exists

Windows administrators end up writing the same checks again and again: which certificates expire
this month, which folders have permissions granted to people instead of groups, which accounts
nobody has used in months. Those scripts usually print text, so their output cannot be filtered,
exported or compared with last week's. WinOpsAudit does those checks as proper PowerShell cmdlets:
they return objects, have help and tests, and only read, so they are meant to be run in production
with read-only accounts.

## What it does

Today: the inventory of the computer it runs on or of many computers at once, its certificates and
those of TLS servers, the permissions of a folder tree, the accounts of an Active Directory domain,
and the catalog of audit rules; and, for any of them, a report and the changes between two runs.

| Cmdlet | Returns |
| --- | --- |
| `Get-WinOpsAuditInventory` | One object for the computer: hardware, operating system, domain, how many updates and the date of the last one |
| `Get-WinOpsAuditComputer` | One object per computer, audited over WinRM many at once: whether it answered, why not, and its inventory |
| `Get-WinOpsAuditUpdate` | One object per installed update |
| `Get-WinOpsAuditSoftware` | One object per installed program, read from the registry (never from `Win32_Product`) |
| `Get-WinOpsAuditCertificate` | One object per certificate in the local stores: days left, algorithm, key and the rules it breaks |
| `Get-WinOpsAuditTlsCertificate` | One object per TLS server: the certificate it presents, and whether it sends the intermediates it should |
| `Get-WinOpsAuditFolderPermission` | One object per permission problem in a folder tree: broken inheritance, users instead of groups, unneeded full control |
| `Get-WinOpsAuditAccount` | One object per finding in an Active Directory domain: unused accounts, passwords that never expire, members of the privileged groups (and through which groups), unconstrained delegation |
| `Get-WinOpsAuditRule` | The audit rules, available and planned |
| `Export-WinOpsAuditReport` | Writes the results of any of the above to an HTML, CSV or JSON report |
| `Compare-WinOpsAuditReport` | One object per difference between two JSON reports: added, removed or changed, and what changed |

This is real output, from the Windows Server 2025 runner of this repository's
[CI](https://github.com/zxxdev/winops-audit/actions/workflows/ci.yml) (the step "Show the inventory
of this runner"), on 2026-11-26:

```powershell
Get-WinOpsAuditInventory | Format-List ComputerName, Model, Processor, CoreCount, MemoryGB, OperatingSystem, UpdateCount, LastUpdateInstalledOn
```

```text
ComputerName          : runnervmbpeip
Model                 : Virtual Machine
Processor             : AMD EPYC 9V45 96-Core Processor
CoreCount             : 2
MemoryGB              : 16
OperatingSystem       : Microsoft Windows Server 2025 Datacenter
UpdateCount           : 3
LastUpdateInstalledOn : 11/12/2026 12:00:00 AM
```

```powershell
Get-WinOpsAuditUpdate
```

```text
HotFixId  Description     InstalledOn InstalledBy
--------  -----------     ----------- -----------
KB5127690 Update          2026-11-12
KB5131079 Security Update 2026-11-12
KB5136489 Update          2026-11-12
```

```powershell
Get-WinOpsAuditSoftware -Name '*PowerShell*', 'Git*', '*Python*'
```

```text
Name                                              Version        Publisher                     Architecture Scope
----                                              -------        ---------                     ------------ -----
Git                                               2.56.1         The Git Development Community x64          Machine
GitHub CLI                                        2.104.0        GitHub, Inc.                  x64          Machine
Miniconda3 py314_26.9.4-1 (Python 3.14.10 64-bit) py314_26.9.4-1 Anaconda, Inc.                x64          Machine
PowerShell 7-x64                                  7.6.10.0       Microsoft Corporation         x64          Machine
PowerShell Extensions for SQL Server 2016         13.2.5026.0    Microsoft Corporation         x64          Machine
Python Launcher                                   3.15.2150.0    Python Software Foundation    x86          Machine
```

The tables are only the default view. The objects keep every property, so they can be filtered and
exported as they are:

```powershell
Get-WinOpsAuditSoftware | Where-Object Architecture -eq 'x86' | Export-Csv .\software-x86.csv
```

The certificates, from the same runner on 2026-11-27 (the step "Show the certificates this runner
sees"). First the local stores: `-ExpiringInDays` lists what expires within that many days, the
expired ones included. The runner's trusted roots are a good example of how much nobody looks at:

```powershell
Get-WinOpsAuditCertificate -StoreName Root -ExpiringInDays 365 | Group-Object -Property Status -NoElement
```

```text
Name     Count
----     -----
Expired    102
Expiring    17
```

Then TLS servers, which works from any system. [badssl.com](https://badssl.com) keeps test servers
that are broken on purpose; `incomplete-chain.badssl.com` does not send its intermediate. Many
computers connect to it anyway, because they find the intermediate themselves; clients that do not
look for it fail. That is rule CRT-003, and why it is judged by what the server sends
([ADR 0003](docs/adr/0003-chain-judged-by-what-the-server-sends.md)):

```powershell
'github.com', 'incomplete-chain.badssl.com', 'expired.badssl.com' | Get-WinOpsAuditTlsCertificate |
    Format-Table ComputerName, DaysLeft, Status, SentCount, ChainStatus, MissingCertificate, Findings
```

```text
ComputerName                DaysLeft Status   SentCount ChainStatus         MissingCertificate                                      Findings
------------                -------- ------   --------- -----------         ------------------                                      --------
github.com                        61 Valid            2 Complete
incomplete-chain.badssl.com       30 Expiring         0 MissingIntermediate CN=YR1, O=Let's Encrypt, C=US; CN=Root YR, O=ISRG, C=US CRT-001; CRT-003
expired.badssl.com             -4246 Expired          2 Complete                                                                    CRT-001
```

The folder permissions, from the same runner on 2026-11-28 (the step "Show the folder permission
audit of a test tree"). The CI builds a small tree with real permissions and known problems
([tests/TestFolderTree.ps1](tests/TestFolderTree.ps1)) and audits it: a folder that does not
inherit, full control for `BUILTIN\Users` (on one folder for everything, on another for the inside
only, written as a generic right), a folder more than 260 characters deep, one inside a folder
whose name ends in a space, and a permission for a user account. `Link` is a junction, so it is
not followed, and says so; `Locked` cannot be listed, and that comes out as an error, never as "no
findings" ([ADR 0004](docs/adr/0004-folder-permissions-judged-by-sid.md)):

```powershell
Get-WinOpsAuditFolderPermission -Path D:\a\_temp\example\Shares | Format-Table Rule, Identity, Rights, AppliesTo, Path
```

```text
WARNING: Skipped D:\a\_temp\example\Shares\Link and everything inside it: it is a junction, a symbolic link or another reparse point.

Rule    Identity                  Rights      AppliesTo                         Path
----    --------                  ------      ---------                         ----
ACL-001                                                                         D:\a\_temp\example\Shares\Broken
ACL-003 BUILTIN\Users             FullControl This folder, subfolders and files D:\a\_temp\example\Shares\GroupFull
ACL-003 BUILTIN\Users             FullControl Subfolders and files only         D:\a\_temp\example\Shares\InheritOnly
ACL-001                                                                         D:\a\_temp\example\Shares\Long\A folder with a long name, level 1 of six\A folder with a long name, level 2 of six\A folder with a long name, level 3 of six\A folder with a long name, level 4 of six\A folder with a long name, level 5 of six\A folder with a long name, level 6 of six
ACL-001                                                                         D:\a\_temp\example\Shares\Trailing \Inner
ACL-002 runnervmop6rv\runneradmin Modify      This folder, subfolders and files D:\a\_temp\example\Shares\UserDirect

Error: Could not list the folders inside D:\a\_temp\example\Shares\Locked: Access to the path '\\?\D:\a\_temp\example\Shares\Locked' is denied.
```

Each object also carries the SID, the account type, whether the entry is inherited, and a line
that says why it matters, so it can be filtered or exported like the rest.

The Active Directory accounts, from the Linux runner on 2026-12-06 (the step "Show the Active
Directory audit of the test lab"). The domain is the [test lab](#the-test-lab), with problems sown
on purpose; it is read over LDAPS by an ordinary account:

```powershell
$audit = @{ Server = '127.0.0.1'; Port = 6636; Credential = $reader; TrustedCertificateDirectory = './out/lab/ca' }
Get-WinOpsAuditAccount @audit | Format-Table -Wrap
```

```text
Rule   Severity Identity      Detail
----   -------- --------      ------
AD-001 Medium   oscar.old     Not used for 400 days: the last sign-in the domain recorded (lastLogonTimestamp) was on 2025-11-01, and that date can be up to 14 days behind.
AD-002 Medium   pat.forever   The password never expires, and the account has no service principal name, so it is taken for a person's. It was last set today, on 2026-12-06.
AD-003 High     Administrator A direct member of Administrators.
AD-003 High     Administrator A direct member of Domain Admins.
AD-003 High     Administrator A direct member of Enterprise Admins.
AD-003 High     Administrator A direct member of Schema Admins.
AD-003 High     nora.nested   In Domain Admins through nested groups: Lab-Helpdesk-Leads > Lab-IT-Admins > Domain Admins.
AD-003 High     paul.primary  Domain Admins is its primary group: a member without being in the group's member list.
AD-004 High     app01$        Trusted for unconstrained delegation: it keeps the Kerberos ticket of whoever connects to it and can act as them anywhere. Whoever takes it over can act as any account that connects, a domain admin included.
```

`Administrator` was not sown: it is the domain's own administrator, a member of four privileged
groups from the start, and AD-003 reports every account that holds one. The evidence of AD-003 says
how each account gets there. `nora.nested` is a domain admin through two nested groups, and
`paul.primary` through its primary group, which no member list shows and the server's own search
through nested groups does not find ([ADR 0006](docs/adr/0006-privileged-groups-walked-down.md)):

```powershell
Get-WinOpsAuditAccount @audit -Rule AD-003 |
    Format-Table Identity, @{ n = 'Group'; e = { $_.Evidence.Group } }, @{ n = 'Via'; e = { $_.Evidence.Via } }, @{ n = 'Path'; e = { $_.Evidence.Path } }
```

```text
Identity      Group             Via          Path
--------      -----             ---          ----
Administrator Administrators    Member       Administrators
Administrator Domain Admins     Member       Domain Admins
Administrator Enterprise Admins Member       Enterprise Admins
Administrator Schema Admins     Member       Schema Admins
nora.nested   Domain Admins     Member       Lab-Helpdesk-Leads > Lab-IT-Admins > Domain Admins
paul.primary  Domain Admins     PrimaryGroup Domain Admins
```

And the rule catalog:

```powershell
Get-WinOpsAuditRule -Area Certificates | Format-Table Id, Severity, Status, Title
```

```text
Id      Severity Status    Title
--      -------- ------    -----
CRT-001 High     Available Certificate expires within the warning window
CRT-002 Medium   Available Weak signature algorithm or key size
CRT-003 Medium   Available Server does not send its full chain
```

The catalog covers four areas. Each rule becomes `Available` when its cmdlet, its tests (a case it
must find and one it must not) and its help are written:

| Area | Rules |
| --- | --- |
| Inventory | Hardware, system and updates through CIM; installed software from the registry |
| Certificates | Expiring soon, weak algorithm, incomplete chain |
| Folder permissions | Broken inheritance, permissions on users instead of groups, unneeded full control |
| Active Directory | Unused accounts, passwords that never expire, privileged groups, unconstrained delegation |

### Reports, and what changed since the last run

The audit cmdlets only return objects; `Export-WinOpsAuditReport` is where they become a file
([ADR 0007](docs/adr/0007-format-only-in-the-report-layer.md)):

- **HTML**, to read or send: one self-contained page with totals by severity and a table per
  kind of object. It runs nothing (no script, and a Content-Security-Policy that allows only its
  own styles), and every value is encoded.
- **CSV**, for a spreadsheet: one kind of object per file, lists joined, nested evidence as JSON,
  and no cell that a spreadsheet would run as a formula.
- **JSON**, to keep: every property, with dates in UTC. `Compare-WinOpsAuditReport` reads two of
  them and matches each object by what identifies it (a certificate by its thumbprint, a finding
  by its account or path, rule and group), so what changes by itself, such as the days left, is
  not reported as a change.

```powershell
Get-WinOpsAuditAccount -Server dc01.contoso.test | Export-WinOpsAuditReport -Path .\accounts-2026-12.json
Compare-WinOpsAuditReport .\accounts-2026-11.json .\accounts-2026-12.json |
    Export-WinOpsAuditReport -Path .\what-changed.html
```

This is real output, from the run of 2026-12-14 of the step "Show what changed between two audits of the test lab" of the
[CI](https://github.com/zxxdev/winops-audit/actions/workflows/ci.yml): the [test lab](#the-test-lab)
audited twice, with `nick.normal` put into Domain Admins and the unused `oscar.old` disabled in
between. The step fails unless the difference is exactly this, and keeps the reports of the run
(HTML, CSV and JSON) as an artifact:

```text
Change  Section                   Name        Summary
------  -------                   ----        -------
Removed Active Directory findings oscar.old   Not used for 400 days: the last sign-in the domain recorded (lastLogonTimestamp) was on 2025-11-09, and that date can be up to 14 days behind.
Added   Active Directory findings nick.normal A direct member of Domain Admins.
```

And the same difference as an HTML report, from the latest push to `main`:

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="https://zxxdev.github.io/winops-audit/screenshots/changes-dark.png">
  <img src="https://zxxdev.github.io/winops-audit/screenshots/changes-light.png" width="1024" alt="The HTML report of the changes between two audits of the test lab: one finding added, AD-003 for nick.normal, now a direct member of Domain Admins, and one removed, AD-001 for oscar.old, an account not used for 400 days that was disabled.">
</picture>

### Many computers at once

`Get-WinOpsAuditComputer` reads the same inventory from a list of computers over WinRM, with CIM:
nothing is installed on them. Several run at the same time, never more than `-ThrottleLimit`
(8 by default), and each has `-TimeoutSeconds` (60) from when its turn starts
([ADR 0008](docs/adr/0008-many-computers-over-winrm.md)):

```powershell
Get-ADComputer -Filter * -SearchBase 'OU=Servers,DC=contoso,DC=test' |
    Get-WinOpsAuditComputer -SecretName 'audit-reader' -ThrottleLimit 20 |
    Export-WinOpsAuditReport -Path .\servers.html
```

Every computer gives one row, and the rows come as each one ends. A computer that fails never
stops the others: its `Status` says what happened, and `Reason` the error.

| Status | Means |
| --- | --- |
| `Ok` | The inventory was read; it is in the `Inventory` property |
| `NoResponse` | Not reached: the name does not resolve, it is off, or WinRM does not listen |
| `AccessDenied` | Reached, and it refused: wrong password, or an account without rights |
| `TimedOut` | No result in time; it was left behind and the next one took its place |
| `Error` | Anything else |

The credential is a `PSCredential`, a secret in a
[SecretManagement](https://github.com/PowerShell/SecretManagement) vault (`-SecretName`, read once
before any computer is reached), or the current user's own logon. It is never turned into text.
On CI's Windows runner, the step "Show audits over WinRM that answer, do not answer and refuse"
audits the runner itself with the credential from a vault, a name that does not exist and a wrong
password, and prints the three results.

The full help of each cmdlet is in [docs/commands](docs/commands/WinOpsAudit/WinOpsAudit.md), and
in PowerShell with `Get-Help <cmdlet> -Full`.

## Quick try

With PowerShell 7.4 or later, on Windows, Linux or macOS:

```powershell
git clone https://github.com/zxxdev/winops-audit.git
cd winops-audit
Import-Module ./src/WinOpsAudit/WinOpsAudit.psd1
Get-WinOpsAuditRule
Get-WinOpsAuditTlsCertificate -ComputerName github.com   # any system
Get-WinOpsAuditInventory                                 # Windows only: reads CIM and the registry
Get-WinOpsAuditCertificate -ExpiringInDays 30            # Windows only: reads the certificate stores
Get-WinOpsAuditFolderPermission -Path D:\Shares          # Windows only: reads NTFS permissions
Get-WinOpsAuditAccount -Server dc01.contoso.test         # any system: reads a domain over LDAPS
Get-WinOpsAuditRule | Export-WinOpsAuditReport -Path ./rules.html   # any result, as a report
```

The module is not on the PowerShell Gallery yet: that is the 1.0 release.

## How it works

```mermaid
flowchart LR
    admin([Administrator]) --> cmd[WinOpsAudit cmdlets<br/>read-only]
    cmd --> inv[Inventory]
    cmd --> many[Many computers<br/>over WinRM, in parallel] --> inv
    cmd --> crt[Certificates]
    cmd --> acl[Folder permissions]
    cmd --> ad[Active Directory]
    inv & crt & acl & ad --> obj[(Objects)]
    obj --> table[Table] & csv[CSV / JSON / HTML] & diff[Compare two runs]
```

Inside the module:

```mermaid
flowchart LR
    manifest[WinOpsAudit.psd1] --> root[WinOpsAudit.psm1]
    root --> public[Public/: cmdlets]
    root --> private[Private/: helpers]
    private --> data[(Data/Rules.psd1)]
    help[en-US/WinOpsAudit-help.xml] -.-> public
```

A standard script module: the manifest says what it exports and what it needs, the cmdlets live
one per file in `Public/`, and helpers that may change freely live in `Private/`. Each outside
source has one private helper and only one: CIM, the registry, the certificate stores, the TLS
connection, folder listings, folder permissions, account lookups and the directory, so the tests
can replace them or, for TLS and the directory, point them at a test server. Other computers
are read through the same CIM helper, given a session to each one, and run side by side by one
engine: a pool of runspaces of its own per call, with a limit and a timeout per computer. The help
is written in Markdown and built into the file `Get-Help` reads, and a format file gives the
objects their default tables. More in [docs/architecture.md](docs/architecture.md).

## The test lab

The Active Directory rules are tested against a real directory server, never a company's: a
**Samba domain controller in a Docker container**, made new on every start, with problems sown on
purpose. One command starts it (it needs Docker with Linux containers):

```powershell
./build.ps1 -Task LabUp     # LDAPS on 127.0.0.1:6636; says how long it took
./build.ps1 -Task Test      # the tests tagged Lab read it as a normal user
./build.ps1 -Task LabDown
```

What it holds is written once, in [lab/seed.json](lab/seed.json): the lab is filled from that file
and the tests read it to know what to expect. Every problem has a **healthy twin** that no rule may
report, because a rule that finds everything is as useless as one that finds nothing:

| Rule | Sown problem | Healthy twin |
| --- | --- | --- |
| AD-001 | `oscar.old`, a person's account unused for 400 days | `anna.recent`, signed in 3 days ago |
| AD-002 | `pat.forever`, a person whose password never expires | `svc-backup`, a service account with the same flag |
| AD-003 | `nora.nested`, a domain admin through two nested groups | `nick.normal`, two nested groups, none privileged |
| AD-003 | `paul.primary`, a domain admin through the primary group only | `penny.plain`, the usual primary group |
| AD-004 | `app01`, a server trusted for unconstrained delegation | `DC1`, the domain controller, which has it by design |

The manifest also lists one object it does not sow: `Administrator`, the domain's own, which
AD-003 must report in the four privileged groups it belongs to from the start. Against the lab,
the whole audit must find exactly what the manifest expects, and nothing else: one finding more is
a false positive and fails the build. Two groups that contain each other check that a search
through nested groups does not go round forever. The passwords and a CA for TLS are made new on
every start, inside the container; the tests trust that CA and never turn the certificate check
off. What Samba cannot show (group policy, several domain controllers, Windows' own LDAP limits) is
listed in [ADR 0005](docs/adr/0005-active-directory-tested-against-samba.md).

## Technical decisions

| Decision | Why |
| --- | --- |
| [Read-only](docs/adr/0001-read-only-module.md) | Can run with read-only accounts, with no change window; a person decides what to fix. |
| [Installed software from the registry](docs/adr/0002-software-from-the-registry.md) | `Win32_Product` is slow and makes Windows check, and sometimes repair, every MSI installation. |
| [Certificate chain judged by what the server sends](docs/adr/0003-chain-judged-by-what-the-server-sends.md) | A computer that already has the intermediate connects anyway; asking it whether the chain is valid would hide the problem. |
| [Folder permissions judged by SID, where they were set](docs/adr/0004-folder-permissions-judged-by-sid.md) | Names change with the language of Windows; a permission inherited by a thousand folders is fixed in one place. |
| [Active Directory tested against Samba](docs/adr/0005-active-directory-tested-against-samba.md) | A real directory server in CI, from one command and without licences; what it cannot show is written down. |
| Active Directory over LDAP, not the `ActiveDirectory` module | The module only exists on Windows and needs a web service Samba does not have; LDAP works on both. |
| [Privileged groups walked down, primary groups included](docs/adr/0006-privileged-groups-walked-down.md) | The server's own search through nested groups misses members through their primary group and gives no path; the path is what has to change. |
| [Objects out, formatting only in the report layer](docs/adr/0007-format-only-in-the-report-layer.md) | Results can be filtered and passed on; one cmdlet writes them as HTML, CSV or JSON, and two runs are compared object by object, by key. |
| [Many computers over WinRM, in a pool of runspaces of its own](docs/adr/0008-many-computers-over-winrm.md) | CIM needs nothing installed on the computers. `Start-ThreadJob`'s limit is shared by the whole session, and `ForEach-Object -Parallel` has no timeout per computer; a pool per call has both. |
| PowerShell 7 only | Runs on Windows and Linux, so the logic is tested on both; Windows PowerShell 5.1 no longer evolves. |
| Help written in Markdown | Reviewed like any other change; [PlatyPS](https://github.com/PowerShell/platyPS) builds it into the help file. |

## Quality

Every pull request runs `./build.ps1` on **Linux and Windows**:

- **PSScriptAnalyzer** with the default rules plus formatting rules; any finding fails the build.
- **Pester** tests, with code coverage measured by Pester; the build fails below 80%.
- **Mocks and the real system.** The unit tests replace the helpers that read CIM and the registry
  with prepared data, so the logic is tested on Linux too. On Windows, more tests run the cmdlets
  against the real system, and the updates are compared with `Get-HotFix`. That test caught a bug
  the mocks could not: on Windows, PowerShell hands over the update dates already converted.
- **Certificates made in the test.** Every certificate the tests use is created by the tests, with
  fixed dates and a fixed clock, so "13 days left" holds whatever day they run. The TLS cmdlet is
  not mocked: the tests start real TLS servers on 127.0.0.1 (one sends its intermediate, one does
  not, one has expired, one never answers) on Linux and Windows. On Windows, a test also adds a
  certificate to the current user's store, finds it, and removes it.
- **A folder tree with real permissions.** The folder permission rules are tested on Linux with
  prepared permissions, and the walk on a real folder tree (with a symbolic link it must not
  follow). On Windows, a test builds a tree with real permissions: broken inheritance, a permission
  for the user running the tests, full control for BUILTIN\Users, generic rights for the inside
  of a folder only, a junction, a folder it cannot list, a folder whose name ends in a space and
  one more than 260 characters deep. The audit must find each problem, and nothing else.
- **A directory server.** On Linux, CI starts the [test lab](#the-test-lab) and the tests read it
  over LDAPS as a normal user: every seeded object is where the manifest says, a password sent
  without TLS is refused, the connection fails when the lab's CA is not trusted, and a search in
  pages of two returns every entry. The account audit must find every sown problem, none of the
  healthy twins, and nothing else; AD-003 is also checked against the server's own search through
  nested groups. If the lab is not running, those tests fail and say how to start it; they are
  never skipped. Windows runners cannot run Linux containers, so there CI runs with `-NoLab`.
- **Many computers, real and made up.** The engine that audits computers side by side is tested on
  Linux and Windows with made-up work: ten targets with a limit of three never run more than three
  at once and do reach three; a target that never ends is cut off at its timeout while the others
  finish; a failure, a name that does not resolve and a refusal each get their own status; results
  come as each target ends; and with `-Verbose` the password appears nowhere. On Windows, CI turns
  WinRM on in its runner, adds a local administrator with a random password kept in a SecretStore
  vault, and the runner audits itself over WinRM: one that answers, one that does not and one that
  refuses. No test reaches a real fleet.
- **Rules that read nothing.** The Active Directory rules judge entries they are given, so the
  unit tests feed them prepared accounts and groups (loops, a primary group inside a nested group,
  disabled accounts, Guest and krbtgt) on any system, with a fixed clock.
- Tests that guard the design: the manifest exports exactly the public cmdlets, every exported
  cmdlet uses a read-only verb, the code calls no command or method that writes (Set-Acl and the
  like; the test reads the syntax tree of every file) and sends no LDAP request that adds, changes
  or deletes, and every cmdlet has a synopsis, a description, an example and a description for
  each parameter.
- **Help check:** the help file built from `docs/commands` must match the one committed.

### Progress and pictures made by CI

The progress badge is not typed by hand. [progress.yml](progress.yml) lists what the module sets
out to do: its cmdlets, its audit rules, the parts of the test lab and the remote audit. Each test names the items
it proves with a tag in brackets, such as `(@inv-001)`, in the text of its `It`, `Context` or
`Describe` block. After the tests, CI reads the catalog with the test results of Linux and of
Windows through [roadmap-badges](https://github.com/zxxdev/roadmap-badges). An item is done when
at least one test proves it and all of them pass. A test that runs only on Windows is skipped on
Linux and counts when it passes on Windows. A tag that matches no item fails the build.

On every push to `main`, CI publishes on [GitHub Pages](https://zxxdev.github.io/winops-audit/)
the badges, the [report](https://zxxdev.github.io/winops-audit/) of every item and the tests that
prove it, and the [history](https://zxxdev.github.io/winops-audit/history.html). It also publishes
the pictures at the top of this page and in [Reports](#reports-and-what-changed-since-the-last-run).
CI audits the test lab, writes the reports, and Chrome with no window takes their pictures in the
light and the dark colour scheme ([build/Save-ReportScreenshot.ps1](build/Save-ReportScreenshot.ps1)).
So they always show what the current code writes.

## Development

```powershell
./build.ps1                    # Bootstrap, Lint, LabUp, Test and HelpCheck
./build.ps1 -NoLab             # the same without the test lab (no Docker needed)
./build.ps1 -Task Lint, Test   # just some steps
```

`Bootstrap` installs the tools pinned in `build/requirements.psd1` (Pester, PSScriptAnalyzer,
PlatyPS, and SecretManagement with SecretStore for the WinRM tests) for the current user. `LabUp`
needs Docker with Linux containers. The tests tagged Remote audit the computer itself over WinRM
and only run with `-Remote`, after `RemoteUp`, which turns WinRM on and adds a local administrator:
it refuses to run anywhere but on a GitHub Actions runner, which is thrown away after the job. See
[CONTRIBUTING.md](CONTRIBUTING.md).

```text
src/WinOpsAudit/     the module: manifest, Public/, Private/, Data/, en-US/ (built help), format file
tests/               Pester tests
lab/                 the test lab: Dockerfile, start and seed scripts, seed.json (what it holds)
docs/commands/       the help, in Markdown (the source)
docs/adr/            decision records
build.ps1            the build, the same locally and in CI
```

## Security and privacy

- **Read-only by design**, and a test enforces it.
- **No credentials in code or output.** `Get-WinOpsAuditAccount` takes a `PSCredential`, or signs in
  as the user running it; never a password as text, and the password only travels inside TLS.
  `Get-WinOpsAuditComputer` takes a `PSCredential` or reads one from a SecretManagement vault, and
  hands it to its runspaces as the same object, never as text. A test reads the syntax tree of
  the code and fails if it ever makes a password out of text or reads one out as text.
- **A lab, never a real company.** The examples use made-up names such as `contoso.test`. The
  Active Directory code is tested against a disposable Samba domain with synthetic data
  ([the test lab](#the-test-lab)). Its passwords are made when it starts and never written to the
  repository; the lab only listens on 127.0.0.1.
- **Reports are the only thing it writes.** `Export-WinOpsAuditReport` writes the one file it is
  given, never replaces an existing file without `-Force`, and supports `-WhatIf`. The HTML runs
  nothing and encodes every value; CSV cells that a spreadsheet would run as a formula are
  neutralised, because the text comes from the audited systems. A report holds what the audit
  found (account names, paths, server names): keep it where those may be kept.
- **TLS with the certificate checked, always.** The module reads a directory over LDAPS only, and
  has no option to skip the certificate check.

Report vulnerabilities privately: see [SECURITY.md](SECURITY.md).

## Limitations and roadmap

- `Get-WinOpsAuditComputer` has been tested on CI's runner auditing itself, not against a real
  fleet: no domain (so no Kerberos), no firewall or slow link between computers, no computer that
  really runs out of time ([ADR 0008](docs/adr/0008-many-computers-over-winrm.md)). It reads only
  the inventory; the other audits still run on one computer, or against one server, at a time. It
  needs WinRM on the computers, and outside a domain, the computers in WinRM's TrustedHosts. Each
  computer is reached from the console directly, never from one server to another.
- `Get-WinOpsAuditUpdate` lists what `Win32_QuickFixEngineering` knows: updates of Windows itself,
  not of other products such as Office, nor Defender's definitions.
- `Get-WinOpsAuditSoftware` does not list Store apps, nor programs installed only for users who
  are not logged on (their part of the registry is not loaded).
- The certificate cmdlets do not check revocation, whether the names in a certificate match the
  service, or which TLS versions and ciphers a server accepts. `Get-WinOpsAuditTlsCertificate`
  only speaks TLS from the first byte: services that switch to TLS later (SMTP with STARTTLS) are
  not supported. When a chain does not reach a root this computer knows, it says `UnknownIssuer`
  instead of guessing; `-CertificateAuthority` takes the certificates of a private PKI.
- `Get-WinOpsAuditFolderPermission` reads folders, not files, and only their access list: not the
  owner, and not the permissions of the share itself, which also limit access over the network.
  Deny entries are not reported. It needs an account that can read the permissions and list the
  folders; what it cannot read comes out as an error, never as "no findings". Junctions, symbolic
  links and other reparse points (DFS links, OneDrive folders) are skipped with a warning.
  Accounts are looked up on the computer running it: on another server's path (`\\fs01\Finance`),
  that server's local accounts come out as Unknown and ACL-002 misses them; the same happens to
  domain accounts if no domain controller answers. Looking them up on the server itself is not
  done yet ([#11](https://github.com/zxxdev/winops-audit/issues/11)).
- 64-bit Windows only (Windows 11 and every Windows Server since 2008 R2 are). Windows PowerShell
  5.1 is not supported.
- The Active Directory rules read the directory over LDAPS; they will not use Microsoft's
  `ActiveDirectory` module, which only exists on Windows. On Windows, a directory whose CA the
  system does not trust needs that CA in the Windows certificate store.
- `Get-WinOpsAuditAccount` reads one domain, the one the server holds. Members of a privileged
  group that live in another domain or forest are not reported, and Enterprise Admins and Schema
  Admins only exist in the root domain of a forest. AD-001 checks people's accounts, not computer
  accounts nobody uses any more. AD-004 finds unconstrained delegation only, not constrained
  delegation with protocol transition nor resource-based constrained delegation. Each of these is
  an [open issue](https://github.com/zxxdev/winops-audit/issues).
- The privileged groups are the eight built-in ones the help lists. Power given in other ways,
  such as groups like DnsAdmins or permissions delegated on the directory itself, is not checked.
- Reports compare well only when made by the same commands: a report does not record which
  cmdlets and parameters made it, so a kind of object found in one report only is counted as all
  added or all removed, with a warning. The HTML tables show the main columns of each kind; the
  CSV and JSON keep every property.
- The test lab is Samba, not Windows Server: group policy, several domain controllers and
  Windows' own LDAP limits cannot be tested with it
  ([ADR 0005](docs/adr/0005-active-directory-tested-against-samba.md)).

| Next | What |
| --- | --- |
| 1.0 | Published on the PowerShell Gallery |

## License

[MIT](LICENSE).
