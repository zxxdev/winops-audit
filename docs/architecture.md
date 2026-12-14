# Architecture

WinOpsAudit is a PowerShell 7 script module. This page shows how it is put together and how it is
built; it grows with the module.

## The module

```mermaid
flowchart LR
    user([Administrator]) -->|Get-WinOpsAudit*| public
    subgraph module [WinOpsAudit]
        manifest[WinOpsAudit.psd1<br/>version, exports] --> root[WinOpsAudit.psm1<br/>loads the files]
        root --> public[Public/<br/>one file per cmdlet]
        root --> private[Private/<br/>helpers, not exported]
        public --> private
        private --> data[(Data/Rules.psd1<br/>rule catalog)]
        help[en-US/WinOpsAudit-help.xml] -.->|Get-Help| public
    end
    public -->|objects| out([Format-Table, other scripts,<br/>Export-WinOpsAuditReport])
```

- **Manifest (`WinOpsAudit.psd1`).** The module's card: its version, the PowerShell it needs (7.4 or
  later) and the cmdlets it exports. PowerShell reads it before loading anything.
- **Public and private.** `Public/` holds the cmdlets people use, one per file; `Private/` holds
  helpers that are not exported and can change freely.
- **Objects, not text.** Cmdlets return objects with a type name (`WinOpsAudit.Rule`,
  `WinOpsAudit.Inventory`...), never formatted text: the caller decides whether it becomes a
  table, a CSV or input for another script.
- **Read-only.** No cmdlet changes what it audits ([ADR 0001](adr/0001-read-only-module.md)); the
  only file written is the report `Export-WinOpsAuditReport` is asked for.
- **Default views.** `WinOpsAudit.Format.ps1xml` says which columns the software, update, computer,
  certificate and folder permission objects show in a table. It changes how they look, not what they hold.

## The inventory

```mermaid
flowchart LR
    inv[Get-WinOpsAuditInventory] --> cim
    inv --> upd[Get-WinOpsAuditUpdate]
    upd --> cim[Get-CimData<br/>the only Get-CimInstance]
    sw[Get-WinOpsAuditSoftware] --> reg[Get-UninstallEntry<br/>the only registry read]
    cim --> classes[(Win32_ComputerSystem, Win32_OperatingSystem,<br/>Win32_BIOS, Win32_Processor,<br/>Win32_QuickFixEngineering)]
    reg --> keys[(Uninstall keys:<br/>64-bit, 32-bit, current user)]
    sw --> filter[Test-InstalledProgram<br/>what Installed apps shows]
    upd & sw --> dates[ConvertFrom-WindowsDate]
```

- **Two doors to Windows.** Everything that only exists on Windows goes through two private helpers:
  `Get-CimData` (CIM) and `Get-UninstallEntry` (registry). The tests replace those two with prepared
  data, so the rest of the logic (sums, filters, dates, errors) runs on Linux too. On Windows, more
  tests run the cmdlets against the real system.
- **Outside Windows** the cmdlets stop before reading anything, with the error id `WindowsOnly`.
- **Errors that stop and errors that do not.** If the computer or its system cannot be read, the
  inventory stops. If only the updates fail, the inventory is still returned, with an error and the
  update summary empty. If one uninstall key cannot be read, the other two are still listed.
- **Software from the registry**, never from `Win32_Product`
  ([ADR 0002](adr/0002-software-from-the-registry.md)). The registry view (64 or 32 bits) is chosen
  explicitly, so the result is the same from a 32-bit or a 64-bit PowerShell.

## The certificates

```mermaid
flowchart LR
    crt[Get-WinOpsAuditCertificate] --> store[Get-StoreCertificate<br/>the only store read]
    tls[Get-WinOpsAuditTlsCertificate] --> hs[Get-TlsCertificateData<br/>the only network connection]
    store --> stores[(LocalMachine / CurrentUser<br/>My, WebHosting, Root...)]
    hs --> server([TLS server])
    crt & tls --> audit[Get-CertificateAudit<br/>CRT-001 expiry, CRT-002 algorithm and key]
    tls --> chain[Test-CertificateChain<br/>CRT-003 what the server did not send]
    audit --> clock[Get-CurrentTime]
```

- **One check, two sources.** `Get-CertificateAudit` describes a certificate and applies CRT-001 and
  CRT-002, whether it comes from a store or from a server. Its clock is `Get-CurrentTime`, so the
  tests set the date instead of depending on the day they run.
- **The stores are opened read-only**, and only if they exist. Like the inventory, the store cmdlet
  only runs on Windows; the tests replace `Get-StoreCertificate` with certificates they make.
- **The TLS cmdlet runs anywhere.** It does the handshake and closes the connection, accepting any
  certificate: an expired one is what the audit wants to see. It is not mocked in the tests: they
  start real TLS servers on 127.0.0.1, with certificates made in the test, on Linux and Windows.
- **The chain is judged by what the server sends**
  ([ADR 0003](adr/0003-chain-judged-by-what-the-server-sends.md)): the chain this computer would
  build is compared with the certificates the server sent, and every intermediate that came from
  this computer is reported as missing.

## The folder permissions

```mermaid
flowchart LR
    acl[Get-WinOpsAuditFolderPermission] -->|walk, depth first| sub[Get-SubFolder<br/>the only folder listing]
    acl --> sec[Get-FolderSecurity<br/>the only permission read]
    sec --> plain[(plain data:<br/>SIDs as text, rights as numbers)]
    plain --> rules[Get-FolderPermissionFinding<br/>ACL-001, ACL-002, ACL-003]
    rules --> who[Resolve-AccountSid<br/>LookupAccountSid, once per SID]
    rules --> rights[Expand-GenericRight,<br/>Format-FileSystemRight, Format-AppliesTo]
```

- **Read, then judge.** `Get-FolderSecurity` asks Windows for the access list of one folder (not
  the owner, not the audit list) and turns it into plain data. `Get-FolderPermissionFinding` judges
  that data and reads nothing itself, so every rule is tested on Linux with prepared folders
  ([ADR 0004](adr/0004-folder-permissions-judged-by-sid.md)).
- **SIDs, not names.** The exceptions are well-known SIDs, the same on a Windows in any language.
  Whether a SID is a user or a group is asked to Windows one SID at a time, and the cmdlet keeps the
  answers for the rest of the run.
- **The walk.** A stack of folders still to visit, depth first and in name order; findings go down
  the pipeline as they are found. Junctions, symbolic links and other reparse points are skipped,
  with a warning for each. A folder that cannot be read or listed writes an error, and the walk
  goes on.
- **Long paths.** The reader uses the extended form of the path (`\\?\C:\...`), so a folder more
  than 260 characters deep is read like any other. The Windows CI checks it on a real tree.

## The directory and the test lab

```mermaid
flowchart LR
    seed[(lab/seed.json<br/>objects + expected rules)] -->|seed.py, before Samba starts| dc
    subgraph container [Container, made new on every start]
        dc[Samba domain controller<br/>contoso.test]
    end
    build[build.ps1 -Task LabUp] -->|docker build, run| container
    container -->|lab CA, reader account| out[(out/lab/)]
    connect[Connect-LdapDirectory<br/>the only connection, LDAPS] -->|127.0.0.1:6636| dc
    search[Search-LdapDirectory<br/>the only request: a paged search] --> connect
    tests[tests/Lab.Tests.ps1] --> search
    tests --> seed
    out --> tests
```

- **LDAP, not the `ActiveDirectory` module.** `Connect-LdapDirectory` opens LDAPS with the LDAP
  client of .NET, which works on Windows and on Linux, and signs in with a `PSCredential` or as the
  current user. The certificate is always checked; a private CA is given as a folder on Linux, and
  goes in the Windows certificate store on Windows.
- **Only searches.** `Search-LdapDirectory` is the only request the module sends, and it always
  asks for the results in pages. A test reads the code to make sure no request that adds, changes
  or deletes appears in it.
- **The lab** is a Samba domain controller in a container, from Debian's official image
  ([ADR 0005](adr/0005-active-directory-tested-against-samba.md)). `lab/start.sh` makes the domain,
  a CA for that run only (its key is deleted once the server certificate is signed) and the
  passwords; `lab/seed.py` creates the objects from `lab/seed.json`, offline, before Samba starts.
  No volume: every start is clean.
- **One source of truth.** The tests read the same `seed.json` to know what to expect, so a change
  to the manifest changes the lab and the tests together. Every problem has a healthy twin that no
  rule may report.

## The Active Directory accounts

```mermaid
flowchart LR
    cmd[Get-WinOpsAuditAccount] -->|root of the server, domain SID,<br/>one filtered search per rule| search[Search-LdapDirectory]
    data[(Data/ActiveDirectory.psd1<br/>flags and SIDs, with sources)] --> cmd
    search --> entry[ConvertFrom-DirectoryEntry<br/>name, SID, kind, flags]
    entry --> r1[Get-InactiveAccountFinding<br/>AD-001]
    entry --> r2[Get-PasswordNeverExpiresFinding<br/>AD-002]
    entry --> r4[Get-DelegationFinding<br/>AD-004]
    cmd -->|privileged groups, by SID| walk[Get-PrivilegedMemberFinding<br/>AD-003, breadth first]
    walk -->|who is in this group?<br/>memberOf or primaryGroupID| search
```

- **The server filters, the rules judge.** Each rule asks the server only for its candidates: the
  flags of `userAccountControl` through the bitwise matching rule, and `lastLogonTimestamp` older
  than the threshold. The rule functions then judge every entry again and read nothing
  themselves, so they are tested with prepared entries, without a directory.
- **The numbers in one place.** The flags of `userAccountControl`, the SIDs of the privileged groups
  and the relative identifiers of Guest and krbtgt live in `Data/ActiveDirectory.psd1`, each with
  the Microsoft page it comes from. Groups are found by SID, never by name.
- **Values as the directory gives them.** A SID arrives as bytes and is turned into text
  (`ConvertFrom-BinarySid`), and back into escaped bytes to go in a filter
  (`ConvertTo-LdapFilterValue -Sid`). Dates come as FILETIME (`lastLogonTimestamp`, `pwdLastSet`) or
  as GeneralizedTime (`whenCreated`). Every name put in a filter is escaped as RFC 4515 says.
- **AD-003 walks down** ([ADR 0006](adr/0006-privileged-groups-walked-down.md)): from each
  privileged group, one paged search per group asks who is in it, by member list or by primary
  group. Breadth first, so the first path to an account is the shortest; a set of visited groups
  stops loops. The search is passed to the walk as a script block, so the tests give it prepared
  groups instead.
- **A rule that fails** writes an error that names it, and the others are still checked; a
  connection that fails, or a server that does not say which domain it holds, stops the command.
  Empty is never taken for clean: AD-003 fails if a privileged group that every domain has cannot
  be read. Against the lab, the whole audit must find exactly what
  `seed.json` expects, and nothing else.

## The reports

```mermaid
flowchart LR
    audit[Get-WinOpsAudit*] -->|objects| export[Export-WinOpsAuditReport]
    kinds[(Data/Reports.psd1<br/>key, name, columns,<br/>what is not a change)] -.-> export & compare
    export --> group[Group-ReportObject<br/>a section per kind]
    group --> value[ConvertTo-ReportValue<br/>dates in UTC, evidence kept]
    value --> json[ConvertTo-ReportJson] & csv[ConvertTo-ReportCsv]
    group --> html[ConvertTo-ReportHtml]
    json & csv & html --> write[one File.WriteAllText]
    write --> files[(report.json / .csv / .html)]
    files -->|two JSON reports| compare[Compare-WinOpsAuditReport]
    compare --> read[Read-ReportFile<br/>System.Text.Json, flat paths]
    compare -->|WinOpsAudit.ReportChange| export
```

- **The only layer that formats** ([ADR 0007](adr/0007-format-only-in-the-report-layer.md)). The
  audit cmdlets return objects; the three formats are built as text by private helpers that write
  nothing, and `Export-WinOpsAuditReport` writes the result with one call. The read-only test of the
  module allows that call, in that file, and no other.
- **One entry per kind of object** in `Data/Reports.psd1`: its section title, the property a person
  knows it by, its key, the properties that are not a change, and the columns of its HTML table. A
  test fails if a cmdlet returns a kind that has no entry.
- **JSON as the record.** It names its format and version, and holds every property with dates in
  UTC. `Read-ReportFile` reads it with `System.Text.Json` and flattens each object into property
  paths (`Evidence.Via`), so the comparison sees exactly the text written.
- **Matched by key, in order.** The older objects wait in a queue per key; each newer object takes
  the first one with its key (changed if any property that counts differs), or is added. What is
  left in the queues was removed. The changes are objects too, so they make a report of their own.

## Many computers

```mermaid
flowchart LR
    cmd[Get-WinOpsAuditComputer] -->|-SecretName| sec[Get-SecretCredential<br/>Get-Secret, once]
    cmd --> engine[Get-ParallelResult<br/>a pool of runspaces per call]
    engine -->|one runspace per computer,<br/>at most ThrottleLimit| remote[Get-RemoteInventory]
    remote -->|New-CimSession over WinRM| inv[Get-WinOpsAuditInventory -CimSession]
    inv --> cim[Get-CimData]
    engine -->|error| why[ConvertTo-TargetFailure<br/>NoResponse, AccessDenied, TimedOut, Error]
    engine -->|as each one ends| rows([one row per computer])
```

- **The engine knows nothing of computers.** `Get-ParallelResult` takes a list of targets and a
  script block, and gives one result per target: its status, its reason, when it started, how
  long it took and what the work returned. The tests drive it with made-up work on any system.
- **A pool of its own, per call** ([ADR 0008](adr/0008-many-computers-over-winrm.md)). The engine
  makes a `RunspacePool` with the module loaded in it and closes it at the end, so the limit
  belongs to that call. It starts the next target only when one ends, which is what gives each
  target its own timeout. It waits on all of them at once in slices of at most 200 ms, so Ctrl+C
  and `Select-Object -First` stop it, and whatever is still running is stopped with it.
- **The work runs inside the module.** A script block belongs to the runspace that made it, so the
  work travels as text and is made again in each runspace, bound to the module there: the private
  helpers are visible to it, and nothing has to be exported for it.
- **A timeout that does not wait.** A target that runs out of time is told to stop and left
  behind; the pool grows by one so it does not take a place. WinRM's own operation timeout, set to
  the same number of seconds, ends the call underneath.
- **Why it failed, from the error itself.** `ConvertTo-TargetFailure` reads the error category,
  the .NET exceptions inside it and the Windows error codes (HRESULT), never the message text,
  which changes with the language of Windows.
- **The same inventory.** `Get-WinOpsAuditInventory` and `Get-WinOpsAuditUpdate` take a
  `-CimSession`, which `Get-CimData` passes to `Get-CimInstance`. Without it, they read this
  computer, as before.
- **The credential, as an object.** It reaches each runspace by reference, in the same process.
  SecretManagement is looked for only when `-SecretName` is used, so the module does not need it.

## The build

```mermaid
flowchart LR
    md[docs/commands/*.md<br/>help, written by hand] -->|Help| maml[en-US/WinOpsAudit-help.xml]
    src[src/] -->|Lint| psa[PSScriptAnalyzer]
    src -->|Test| pester[Pester: results + coverage]
    lab[lab/] -->|LabUp| pester
    winrm[WinRM, an account, a vault] -->|RemoteUp, CI's Windows runner only| pester
    maml --> pester
    maml -->|HelpCheck| diff{same as committed?}
```

`build.ps1` runs the same steps locally and in CI, on Linux and Windows. The tools it uses are
pinned in `build/requirements.psd1`. On Windows, CI runs it with `-NoLab`: GitHub's Windows
runners cannot run Linux containers, so the tests tagged `Lab` run on Linux only. Instead, it runs
`RemoteUp` and `-Remote` there: the runner turns WinRM on, gets a local administrator whose
random password only a SecretStore vault knows, and the tests tagged `Remote` audit the runner
over WinRM. `RemoteUp` refuses to run anywhere else, because it changes the computer.
