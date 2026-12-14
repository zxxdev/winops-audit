# The report layer: Export-WinOpsAuditReport writes HTML, CSV or JSON, and
# Compare-WinOpsAuditReport reads two JSON reports and says what changed. The objects are
# prepared here with the type names and properties the audit cmdlets give, so this runs on any
# system. A last block audits a real folder tree on Windows, changes it on purpose, audits it
# again and compares the two reports.

# Variables set in BeforeAll are read in the It blocks, which the analyzer does not follow; and
# the New- helper only builds objects in memory.
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: set in BeforeAll, read in It.')]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
    Justification = 'The helpers make objects in memory; they change nothing on the system.')]
param()

BeforeAll {
    $manifest = Join-Path $PSScriptRoot '../src/WinOpsAudit/WinOpsAudit.psd1'
    Import-Module $manifest -Force

    $utc = [System.DateTimeKind]::Utc

    # An Active Directory finding as Get-WinOpsAuditAccount gives it (AD-003).
    function New-AccountFinding {
        param(
            [string] $Identity = 'alice',
            [string] $Group = 'Domain Admins',
            [string] $GroupSid = 'S-1-5-21-1004336348-1177238915-682003330-512',
            [string] $Via = 'Member',
            [datetime] $CheckedAt = [datetime]::new(2026, 12, 14, 8, 0, 0, $utc)
        )
        [pscustomobject]@{
            PSTypeName        = 'WinOpsAudit.AccountFinding'
            Domain            = 'contoso.test'
            Rule              = 'AD-003'
            Severity          = 'High'
            Identity          = $Identity
            ObjectClass       = 'User'
            Enabled           = $true
            DistinguishedName = "CN=$Identity,OU=Lab,DC=contoso,DC=test"
            Detail            = "Member of $Group through Lab Admins."
            Evidence          = [pscustomobject]@{
                Group    = $Group
                GroupSid = $GroupSid
                Path     = @('Lab Admins', $Group)
                Via      = $Via
            }
            Server            = 'dc1.contoso.test'
            CheckedAt         = $CheckedAt
        }
    }

    # A certificate as Get-WinOpsAuditCertificate gives it.
    function New-StoreCertificate {
        param(
            [string] $Thumbprint = 'A1B2C3D4E5F60718293A4B5C6D7E8F9012345678',
            [string] $Subject = 'CN=web.contoso.test',
            [string] $Status = 'Expiring',
            [int] $DaysLeft = 13
        )
        [pscustomobject]@{
            PSTypeName   = 'WinOpsAudit.Certificate'
            ComputerName = 'SRV01'
            Store        = 'LocalMachine\My'
            Subject      = $Subject
            DnsNames     = @('web.contoso.test', 'www.contoso.test')
            Thumbprint   = $Thumbprint
            NotAfter     = [datetime]::new(2026, 12, 27, 0, 0, 0, $utc)
            DaysLeft     = $DaysLeft
            Status       = $Status
            Findings     = 'CRT-001'
        }
    }

    # A folder permission finding as Get-WinOpsAuditFolderPermission gives it.
    function New-FolderFinding {
        param([string] $Rights = 'Modify')
        [pscustomobject]@{
            PSTypeName   = 'WinOpsAudit.FolderPermissionFinding'
            ComputerName = 'FS01'
            Path         = 'D:\Shares\Finance'
            Rule         = 'ACL-002'
            Severity     = 'Medium'
            Identity     = 'CONTOSO\alice'
            Sid          = 'S-1-5-21-1004336348-1177238915-682003330-1104'
            AccountType  = 'User'
            Rights       = $Rights
            IsInherited  = $false
            AppliesTo    = 'This folder, subfolders and files'
            Detail       = "$Rights is granted to the user CONTOSO\alice, not to a group."
        }
    }
}

AfterAll {
    Remove-Module WinOpsAudit -ErrorAction Ignore
}

Describe 'Export-WinOpsAuditReport (@cmdlet.export-report)' {
    BeforeEach {
        Mock -ModuleName WinOpsAudit Get-CurrentTime { [datetime]::new(2026, 12, 14, 9, 30, 0, [System.DateTimeKind]::Utc) }
    }

    It 'knows every kind of object the cmdlets return, with a key, a name and columns' {
        $types = (Import-PowerShellDataFile (Join-Path $PSScriptRoot '../src/WinOpsAudit/Data/Reports.psd1')).Types
        $returned = Get-Command -Module WinOpsAudit | Where-Object Name -NE 'Export-WinOpsAuditReport' |
            ForEach-Object { $_.OutputType.Name }
        $returned.Count | Should -BeGreaterThan 8
        foreach ($name in $returned) {
            $types.Keys | Should -Contain $name -Because "Export-WinOpsAuditReport must take the $name objects"
            $types[$name].Key.Count | Should -BeGreaterThan 0
            $types[$name].Name | Should -BeIn $types[$name].Columns -Because "the name of a $name is shown in its table"
        }
    }

    Context 'JSON' {
        It 'keeps every property, the evidence inside and the dates in UTC, grouped by kind of object' {
            $file = Join-Path $TestDrive 'audit.json'
            (New-AccountFinding), (New-StoreCertificate), (New-AccountFinding -Identity 'bob') |
                Export-WinOpsAuditReport -Path $file

            $text = Get-Content -LiteralPath $file -Raw
            $text | Should -Match '"CheckedAt": "2026-12-14T08:00:00.0000000Z"'
            $text | Should -Match '"createdAt": "2026-12-14T09:30:00.0000000Z"'
            $report = $text | ConvertFrom-Json
            $report.format | Should -Be 'WinOpsAudit.Report'
            $report.version | Should -Be 1
            $report.title | Should -Be 'WinOpsAudit report'
            $report.module | Should -Be (Get-Module WinOpsAudit).Version.ToString()
            $report.sections.type | Should -Be 'WinOpsAudit.AccountFinding', 'WinOpsAudit.Certificate'
            $report.sections | ForEach-Object count | Should -Be 2, 1
            $report.sections[0].items.Identity | Should -Be 'alice', 'bob'
            $report.sections[0].items[0].Evidence.Path | Should -Be 'Lab Admins', 'Domain Admins'
            $report.sections[1].items[0].DnsNames | Should -Be 'web.contoso.test', 'www.contoso.test'
        }

        It 'gives the same date for the same moment, whatever time zone the object was made in' {
            $moment = [datetime]::new(2026, 12, 14, 8, 0, 0, $utc)
            New-AccountFinding -CheckedAt $moment.ToLocalTime() | Export-WinOpsAuditReport -Path (Join-Path $TestDrive 'local.json')
            New-AccountFinding -CheckedAt $moment | Export-WinOpsAuditReport -Path (Join-Path $TestDrive 'utc.json')
            Get-Content (Join-Path $TestDrive 'local.json') -Raw | Should -BeExactly (Get-Content (Join-Path $TestDrive 'utc.json') -Raw)
        }

        It 'takes a list given to -InputObject, not only the pipeline' {
            $file = Join-Path $TestDrive 'list.json'
            Export-WinOpsAuditReport -Path $file -InputObject @((New-StoreCertificate), (New-StoreCertificate -Thumbprint 'FF'))
            (Get-Content -LiteralPath $file -Raw | ConvertFrom-Json).sections[0].count | Should -Be 2
        }
    }

    Context 'CSV' {
        It 'writes a row per object, lists joined and the evidence as JSON, with the dates in UTC' {
            $file = Join-Path $TestDrive 'accounts.csv'
            New-AccountFinding | Export-WinOpsAuditReport -Path $file
            $row = Import-Csv -LiteralPath $file
            $row.Identity | Should -Be 'alice'
            $row.CheckedAt | Should -Be '2026-12-14T08:00:00.0000000Z'
            $row.Enabled | Should -Be 'True'
            ($row.Evidence | ConvertFrom-Json).Group | Should -Be 'Domain Admins'
            $row.Evidence | Should -Not -Match 'System\.|PSCustomObject'

            New-StoreCertificate | Export-WinOpsAuditReport -Path (Join-Path $TestDrive 'certificates.csv')
            (Import-Csv -LiteralPath (Join-Path $TestDrive 'certificates.csv')).DnsNames | Should -Be 'web.contoso.test; www.contoso.test'
        }

        It 'starts with a byte order mark, so a spreadsheet reads the text as UTF-8' {
            $file = Join-Path $TestDrive 'bom.csv'
            New-AccountFinding -Identity "jos$([char]0xE9)" | Export-WinOpsAuditReport -Path $file
            [System.IO.File]::ReadAllBytes($file)[0..2] | Should -Be 0xEF, 0xBB, 0xBF
            (Import-Csv -LiteralPath $file).Identity | Should -Be "jos$([char]0xE9)"
        }

        It 'keeps a spreadsheet from running a value as a formula, but leaves negative numbers alone' {
            $file = Join-Path $TestDrive 'formula.csv'
            $finding = New-AccountFinding -Identity '=HYPERLINK("https://example.invalid","x")'
            $finding | Export-WinOpsAuditReport -Path $file
            (Import-Csv -LiteralPath $file).Identity | Should -BeExactly "'=HYPERLINK(`"https://example.invalid`",`"x`")"

            New-StoreCertificate -Status 'Expired' -DaysLeft -3 | Export-WinOpsAuditReport -Path (Join-Path $TestDrive 'negative.csv')
            (Import-Csv -LiteralPath (Join-Path $TestDrive 'negative.csv')).DaysLeft | Should -BeExactly '-3'
        }

        It 'warns when there are no objects, because the file is then empty, without a header row' {
            $file = Join-Path $TestDrive 'nothing.csv'
            @() | Export-WinOpsAuditReport -Path $file -WarningVariable warnings -WarningAction SilentlyContinue
            $warnings.Count | Should -Be 1
            "$($warnings[0])" | Should -Match 'no objects to write'
            [System.IO.File]::ReadAllBytes($file) | Should -Be 0xEF, 0xBB, 0xBF

            New-AccountFinding | Export-WinOpsAuditReport -Path (Join-Path $TestDrive 'one.csv') -WarningVariable none
            $none | Should -BeNullOrEmpty
        }

        It 'refuses two kinds of object in one file, and writes nothing' {
            $file = Join-Path $TestDrive 'mixed.csv'
            { (New-AccountFinding), (New-StoreCertificate) | Export-WinOpsAuditReport -Path $file } |
                Should -Throw -ErrorId 'MixedKinds,Export-WinOpsAuditReport'
            $file | Should -Not -Exist
        }
    }

    Context 'HTML' {
        BeforeAll {
            Mock -ModuleName WinOpsAudit Get-CurrentTime { [datetime]::new(2026, 12, 14, 9, 30, 0, [System.DateTimeKind]::Utc) }
            $file = Join-Path $TestDrive 'audit.html'
            $finding = New-AccountFinding -Identity '<script>alert(1)</script>'
            $finding, (New-StoreCertificate) | Export-WinOpsAuditReport -Path $file -Title 'Audit of <contoso>'
            $html = Get-Content -LiteralPath $file -Raw
        }

        It 'is one page that runs nothing: no script, and a policy that allows only its own style' {
            $html | Should -Match '^<!DOCTYPE html>'
            $html | Should -Not -Match '<script|<img|<link|<iframe|\son\w+\s*='
            $html -match '<style>([\s\S]*?)</style>' | Should -BeTrue
            $style = $Matches[1]
            $hash = [Convert]::ToBase64String([System.Security.Cryptography.SHA256]::HashData([System.Text.Encoding]::UTF8.GetBytes($style)))
            $html | Should -Match ([regex]::Escape("default-src 'none'; style-src 'sha256-$hash'"))
        }

        It 'shows what an audited system sent as text, never as HTML' {
            $html | Should -Match ([regex]::Escape('&lt;script&gt;alert(1)&lt;/script&gt;'))
            $html | Should -Match ([regex]::Escape('<title>Audit of &lt;contoso&gt;</title>'))
        }

        It 'sums up each kind of object, and gives each its own table' {
            $html | Should -Match ([regex]::Escape('<a href="#section-1">Active Directory findings</a>'))
            $html | Should -Match ([regex]::Escape('<span class="tag tone-high">High 1</span>'))
            $html | Should -Match ([regex]::Escape('<span class="tag tone-medium">Expiring 1</span>'))
            $html | Should -Match ([regex]::Escape('<h2 id="section-2">Certificates in the stores (1)</h2>'))
            $html | Should -Match ([regex]::Escape('<div class="total tone-high"><b>1</b><span>High</span></div>'))
        }

        It 'shows dates in UTC to the minute, true as Yes and numbers to the right' {
            $html | Should -Match ([regex]::Escape('Made on 2026-12-14 09:30 UTC'))
            $html | Should -Match ([regex]::Escape('<td class="nw">2026-12-27 00:00</td>'))
            $html | Should -Match ([regex]::Escape('<td class="nw">Yes</td>'))
            $html | Should -Match ([regex]::Escape('<td class="num">13</td>'))
        }

        It 'heads the columns in plain words, and names a rule when the pointer rests on its id' {
            $html | Should -Match ([regex]::Escape('<th scope="col" class="num">Days left</th>'))
            $html | Should -Match ([regex]::Escape('<th scope="col">Expires</th>'))
            $html | Should -Match ([regex]::Escape('<abbr title="Member of a privileged group, nested groups included">AD-003</abbr>'))
        }

        It 'counts problems in the totals, not the severities of the rule catalog' {
            $file = Join-Path $TestDrive 'rules.html'
            Get-WinOpsAuditRule | Export-WinOpsAuditReport -Path $file
            $page = Get-Content -LiteralPath $file -Raw
            $page | Should -Not -Match 'class="totals"'
            $page | Should -Match ([regex]::Escape('<a href="#section-1">Audit rules</a>'))
        }

        It 'puts what is most serious first' {
            $low = New-AccountFinding -Identity 'medium.first'
            $low.Severity = 'Medium'
            $file = Join-Path $TestDrive 'order.html'
            $low, (New-AccountFinding -Identity 'high.second') | Export-WinOpsAuditReport -Path $file
            $page = Get-Content -LiteralPath $file -Raw
            $page.IndexOf('high.second') | Should -BeLessThan $page.IndexOf('medium.first')
        }

        It 'says so when there is nothing to report' {
            $empty = Join-Path $TestDrive 'empty.html'
            @() | Export-WinOpsAuditReport -Path $empty
            Get-Content -LiteralPath $empty -Raw | Should -Match 'Nothing to report'
        }
    }

    Context 'The file' {
        It 'takes the format from -Format when the name does not tell it' {
            $file = Join-Path $TestDrive 'audit.txt'
            New-StoreCertificate | Export-WinOpsAuditReport -Path $file -Format Json
            (Get-Content -LiteralPath $file -Raw | ConvertFrom-Json).format | Should -Be 'WinOpsAudit.Report'
        }

        It 'stops before the audit sends anything when it cannot tell the format' {
            $file = Join-Path $TestDrive 'audit.txt2'
            { New-StoreCertificate | Export-WinOpsAuditReport -Path $file } |
                Should -Throw -ErrorId 'UnknownFormat,Export-WinOpsAuditReport'
            $file | Should -Not -Exist
        }

        It 'stops when the folder does not exist' {
            { New-StoreCertificate | Export-WinOpsAuditReport -Path (Join-Path $TestDrive 'nowhere/audit.json') } |
                Should -Throw -ErrorId 'FolderNotFound,Export-WinOpsAuditReport'
        }

        It 'does not replace a file that is there, unless -Force' {
            $file = Join-Path $TestDrive 'kept.json'
            Set-Content -LiteralPath $file -Value 'kept'
            { New-StoreCertificate | Export-WinOpsAuditReport -Path $file } |
                Should -Throw -ErrorId 'FileExists,Export-WinOpsAuditReport'
            Get-Content -LiteralPath $file | Should -Be 'kept'

            New-StoreCertificate | Export-WinOpsAuditReport -Path $file -Force
            (Get-Content -LiteralPath $file -Raw | ConvertFrom-Json).format | Should -Be 'WinOpsAudit.Report'
            Get-ChildItem -LiteralPath $TestDrive -Force -Filter '.kept.json.*' | Should -BeNullOrEmpty -Because 'the file it writes first is moved into place'
        }

        # On Windows a folder marked read-only still takes new files, and root can write anywhere.
        It 'keeps the old report whole when the new one cannot be written' -Skip:($IsWindows -or [System.Environment]::UserName -eq 'root') {
            $folder = Join-Path $TestDrive 'locked'
            $null = New-Item -ItemType Directory -Path $folder
            $file = Join-Path $folder 'audit.json'
            New-StoreCertificate | Export-WinOpsAuditReport -Path $file
            $before = Get-Content -LiteralPath $file -Raw
            [System.IO.File]::SetUnixFileMode($folder, [System.IO.UnixFileMode] 'UserRead, UserExecute')
            try {
                { New-AccountFinding | Export-WinOpsAuditReport -Path $file -Force } |
                    Should -Throw -ErrorId 'ReportNotWritten,Export-WinOpsAuditReport'
            } finally {
                [System.IO.File]::SetUnixFileMode($folder, [System.IO.UnixFileMode] 'UserRead, UserWrite, UserExecute')
            }
            Get-Content -LiteralPath $file -Raw | Should -BeExactly $before
            @(Get-ChildItem -LiteralPath $folder -Force).Name | Should -Be 'audit.json'
        }

        It 'writes nothing with -WhatIf' {
            $file = Join-Path $TestDrive 'whatif.json'
            New-StoreCertificate | Export-WinOpsAuditReport -Path $file -WhatIf
            $file | Should -Not -Exist
        }

        It 'returns the file with -PassThru, and nothing without it' {
            $file = Join-Path $TestDrive 'passthru.json'
            $result = New-StoreCertificate | Export-WinOpsAuditReport -Path $file -PassThru
            $result | Should -BeOfType [System.IO.FileInfo]
            $result.FullName | Should -Be (Get-Item -LiteralPath $file).FullName
            New-StoreCertificate | Export-WinOpsAuditReport -Path $file -Force | Should -BeNullOrEmpty
        }

        It 'writes an error for an object that is not a WinOpsAudit result, and keeps the rest' {
            $file = Join-Path $TestDrive 'foreign.json'
            'some text', (New-StoreCertificate) | Export-WinOpsAuditReport -Path $file -ErrorVariable problems -ErrorAction SilentlyContinue
            $problems.Count | Should -Be 1
            $problems[0].FullyQualifiedErrorId | Should -Be 'NotAnAuditObject,Export-WinOpsAuditReport'
            (Get-Content -LiteralPath $file -Raw | ConvertFrom-Json).sections | ForEach-Object count | Should -Be 1
        }
    }
}

Describe 'Compare-WinOpsAuditReport (@cmdlet.compare-report)' {
    BeforeAll {
        # Writes the objects as a JSON report in the test drive and gives its path.
        function Save-Report {
            param([string] $Name, [object[]] $Object)
            $path = Join-Path $TestDrive "$Name.json"
            $Object | Export-WinOpsAuditReport -Path $path -Force
            $path
        }
    }

    BeforeEach {
        Mock -ModuleName WinOpsAudit Get-CurrentTime { [datetime]::new(2026, 12, 14, 9, 30, 0, [System.DateTimeKind]::Utc) }
    }

    It 'finds nothing between two runs that differ only in what changes by itself' {
        $before = Save-Report 'before' @(
            (New-AccountFinding -CheckedAt ([datetime]::new(2026, 12, 7, 8, 0, 0, $utc)))
            (New-StoreCertificate -DaysLeft 20))
        Mock -ModuleName WinOpsAudit Get-CurrentTime { [datetime]::new(2026, 12, 21, 9, 30, 0, [System.DateTimeKind]::Utc) }
        $finding = New-AccountFinding
        $finding.Detail = 'Text written from the other properties, worded differently.'
        $finding.Server = '192.0.2.10'
        $after = Save-Report 'after' @($finding, (New-StoreCertificate -DaysLeft 13))

        Compare-WinOpsAuditReport -ReferencePath $before -DifferencePath $after | Should -BeNullOrEmpty
    }

    It 'finds an added, a removed and a changed object' {
        $before = Save-Report 'before' @(
            (New-StoreCertificate -Thumbprint 'AA' -Status 'Expiring')
            (New-StoreCertificate -Thumbprint 'BB' -Subject 'CN=old.contoso.test'))
        $after = Save-Report 'after' @(
            (New-StoreCertificate -Thumbprint 'AA' -Status 'Expired' -DaysLeft -1)
            (New-StoreCertificate -Thumbprint 'CC' -Subject 'CN=new.contoso.test'))

        $changes = Compare-WinOpsAuditReport $before $after
        $changes.Count | Should -Be 3
        $changes[0].PSObject.TypeNames | Should -Contain 'WinOpsAudit.ReportChange'
        $changes | ForEach-Object { "$($_.Change) $($_.Key)" } | Should -Be @(
            'Changed SRV01 | LocalMachine\My | AA'
            'Removed SRV01 | LocalMachine\My | BB'
            'Added SRV01 | LocalMachine\My | CC')

        $changed = $changes[0]
        $changed.Section | Should -Be 'Certificates in the stores'
        $changed.Changes.Property | Should -Be 'Status'
        $changed.Changes.Before | Should -Be 'Expiring'
        $changed.Changes.After | Should -Be 'Expired'
        $changed.Summary | Should -Be 'Status: Expiring -> Expired'
        $changes[2].Name | Should -Be 'CN=new.contoso.test'
        $changes[2].Summary | Should -Be 'Status: Expiring; DaysLeft: 13; NotAfter: 2026-12-27T00:00:00.0000000Z; Findings: CRT-001'
        $changes[2].Item.Subject | Should -Be 'CN=new.contoso.test'
        $changes[2].DifferenceCreatedAt | Should -Be ([datetime]::new(2026, 12, 14, 9, 30, 0, $utc))
    }

    It 'finds a change inside the evidence' {
        $before = Save-Report 'before' @(New-AccountFinding -Via 'Member')
        $after = Save-Report 'after' @(New-AccountFinding -Via 'PrimaryGroup')

        $change = Compare-WinOpsAuditReport $before $after
        $change.Change | Should -Be 'Changed'
        $change.Rule | Should -Be 'AD-003'
        $change.Severity | Should -Be 'High'
        $change.Summary | Should -Be 'Evidence.Via: Member -> PrimaryGroup'
    }

    It 'tells apart one account in two privileged groups, by the SID of the group' {
        $enterprise = 'S-1-5-21-1004336348-1177238915-682003330-519'
        $before = Save-Report 'before' @(
            (New-AccountFinding)
            (New-AccountFinding -Group 'Enterprise Admins' -GroupSid $enterprise))
        $after = Save-Report 'after' @(New-AccountFinding)

        $change = Compare-WinOpsAuditReport $before $after
        $change.Change | Should -Be 'Removed'
        $change.Key | Should -BeLike "*| $enterprise"
        $change.Item.Evidence.Group | Should -Be 'Enterprise Admins'
    }

    It 'matches objects with the same key in order, the first with the first' {
        $before = Save-Report 'before' @((New-FolderFinding -Rights 'Modify'), (New-FolderFinding -Rights 'Write'))
        $after = Save-Report 'after' @(New-FolderFinding -Rights 'Modify')

        $change = Compare-WinOpsAuditReport $before $after
        $change.Change | Should -Be 'Removed'
        $change.Key | Should -BeLike '* (#2)'
        $change.Item.Rights | Should -Be 'Write'
    }

    It 'warns when a kind of object is in one report only, and counts them all as added' {
        $before = Save-Report 'before' @(New-StoreCertificate)
        $after = Save-Report 'after' @((New-StoreCertificate), (New-FolderFinding))

        $changes = Compare-WinOpsAuditReport $before $after -WarningVariable warnings -WarningAction SilentlyContinue
        $changes.Change | Should -Be 'Added'
        $changes.Type | Should -Be 'WinOpsAudit.FolderPermissionFinding'
        $warnings.Count | Should -Be 1
        "$($warnings[0])" | Should -Match 'only in the newer report'
    }

    It 'gives changes that make a report of their own' {
        $before = Save-Report 'before' @(New-StoreCertificate -Status 'Expiring')
        $after = Save-Report 'after' @(New-StoreCertificate -Status 'Expired')
        $file = Join-Path $TestDrive 'changes.html'
        Compare-WinOpsAuditReport $before $after | Export-WinOpsAuditReport -Path $file -Title 'What changed'

        $html = Get-Content -LiteralPath $file -Raw
        # One section, and the totals already count it: no summary saying the same again.
        $html | Should -Not -Match 'id="summary"'
        $html | Should -Match ([regex]::Escape('<h2 id="section-1">Changes between two runs (1)</h2>'))
        # To the second, so two runs made in the same minute do not read as the same run.
        $html | Should -Match ([regex]::Escape('Compares the run of 2026-12-14 09:30:00 UTC (before) with the run of 2026-12-14 09:30:00 UTC (after).'))
        # A certificate that changes is neither good nor bad news: an outlined, neutral tag.
        $html | Should -Match ([regex]::Escape('<span class="tag chg chg-changed tone-none">Changed</span>'))
        $html | Should -Match ([regex]::Escape('<div class="total chg-changed tone-none"><b>1</b><span>Changed</span></div>'))
        $html | Should -Match ([regex]::Escape('Status: Expiring -&gt; Expired'))
    }

    It 'shows a finding that appears as bad news and one that goes as good news' {
        $before = Save-Report 'before' @(New-AccountFinding -Identity 'gone')
        $after = Save-Report 'after' @(New-AccountFinding -Identity 'new')
        $file = Join-Path $TestDrive 'findings.html'
        Compare-WinOpsAuditReport $before $after | Export-WinOpsAuditReport -Path $file

        $html = Get-Content -LiteralPath $file -Raw
        $html | Should -Match ([regex]::Escape('<span class="tag chg chg-added tone-high">Added</span>'))
        $html | Should -Match ([regex]::Escape('<span class="tag chg chg-removed tone-ok">Removed</span>'))
        $html.IndexOf('<td class="nw">new</td>') | Should -BeLessThan $html.IndexOf('<td class="nw">gone</td>') -Because 'what is new comes first'
    }

    Context 'A file that is not a report it can read' {
        It 'stops for a file that does not exist' {
            $other = Save-Report 'other' @(New-StoreCertificate)
            { Compare-WinOpsAuditReport (Join-Path $TestDrive 'missing.json') $other } |
                Should -Throw -ErrorId 'ReportNotFound,Compare-WinOpsAuditReport'
        }

        It 'stops for <Case>' -ForEach @(
            @{ Case = 'text that is not JSON'; Content = 'not json'; Message = 'is not valid JSON' }
            @{ Case = 'JSON that is not a report'; Content = '{"items": []}'; Message = 'is not a WinOpsAudit report' }
            @{ Case = 'a report of a newer version'; Content = '{"format": "WinOpsAudit.Report", "version": 2, "sections": []}'; Message = 'version 2' }
            @{ Case = 'a section without its items'; Content = '{"format": "WinOpsAudit.Report", "version": 1, "sections": [{"type": "WinOpsAudit.Rule"}]}'; Message = 'without a type or a list of items' }
        ) {
            $bad = Join-Path $TestDrive 'bad.json'
            Set-Content -LiteralPath $bad -Value $Content
            $other = Save-Report 'other' @(New-StoreCertificate)
            { Compare-WinOpsAuditReport $bad $other } | Should -Throw -ErrorId 'NotAReport,Compare-WinOpsAuditReport' -ExpectedMessage "*$Message*"
        }
    }

    Context 'On a real Windows folder tree' -Skip:(-not $IsWindows) {
        BeforeAll {
            . (Join-Path $PSScriptRoot 'TestFolderTree.ps1')
            $tree = New-TestFolderTree -Path (Join-Path $TestDrive 'Real')
            $users = [System.Security.Principal.SecurityIdentifier]::new('S-1-5-32-545')
        }

        AfterAll {
            Remove-TestFolderTree -Tree $tree
        }

        It 'shows a change made on purpose between two runs, and nothing else' {
            # Locked cannot be listed: that error is the same in both runs and is not a finding.
            $before = Join-Path $TestDrive 'tree-before.json'
            Get-WinOpsAuditFolderPermission -Path $tree.Root -ErrorAction SilentlyContinue | Export-WinOpsAuditReport -Path $before

            # Full control for BUILTIN\Users on a clean folder (a new ACL-003), and the folder
            # with broken inheritance deleted (its ACL-001 goes).
            Edit-TestFolderAcl -Path (Join-Path $tree.Root 'Clean') -Change {
                param($security)
                $security.AddAccessRule((New-TestAccessRule -Sid $users -Rights FullControl))
            }
            [System.IO.Directory]::Delete((Join-Path $tree.Root 'Broken'), $true)

            $after = Join-Path $TestDrive 'tree-after.json'
            Get-WinOpsAuditFolderPermission -Path $tree.Root -ErrorAction SilentlyContinue | Export-WinOpsAuditReport -Path $after

            $changes = @(Compare-WinOpsAuditReport $before $after)
            $changes | ForEach-Object { "$($_.Change) $($_.Rule) $(Split-Path -Leaf $_.Item.Path) $($_.Item.Identity)" } |
                Should -Be @(
                    'Removed ACL-001 Broken '
                    'Added ACL-003 Clean BUILTIN\Users')
        }
    }
}
