# The folder permission audit. The rules judge prepared folders, so they run on Linux too. The
# cmdlet walks a real folder tree made in the test, with the two private helpers that read
# Windows replaced: the permissions of a folder (Get-FolderSecurity) and the kind of account
# behind a SID (Resolve-AccountSid). A last block builds a tree with real permissions and audits
# it with nothing replaced, on Windows only.

# Variables set in BeforeAll are read in the It blocks, which the analyzer does not follow; and
# the New- helpers only build objects in memory.
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: set in BeforeAll, read in It.')]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
    Justification = 'The helpers make objects in memory; they change nothing on the system.')]
param()

BeforeAll {
    $manifest = Join-Path $PSScriptRoot '../src/WinOpsAudit/WinOpsAudit.psd1'
    Import-Module $manifest -Force

    $right = @{
        FullControl    = 0x1F01FFL
        Modify         = 0x1301BFL
        ReadAndExecute = 0x1200A9L
        GenericAll     = 0x10000000L
        WriteDac       = 0x40000L
        WriteOwner     = 0x80000L
    }
    $domain = 'S-1-5-21-1004336348-1177238915-682003330'
    # Not $sid: PowerShell does not tell $sid from $Sid, the parameter of the mocked helpers.
    $sidOf = @{
        Administrators = 'S-1-5-32-544'
        Users          = 'S-1-5-32-545'
        System         = 'S-1-5-18'
        CreatorOwner   = 'S-1-3-0'
        DomainAdmins   = "$domain-512"
        Alice          = "$domain-1104"
        Finance        = "$domain-1105"
        Gone           = "$domain-1199"
    }
    $account = @{
        ($sidOf.Administrators) = @{ Name = 'BUILTIN\Administrators'; AccountType = 'Group' }
        ($sidOf.Users)          = @{ Name = 'BUILTIN\Users'; AccountType = 'Group' }
        ($sidOf.System)         = @{ Name = 'NT AUTHORITY\SYSTEM'; AccountType = 'WellKnown' }
        ($sidOf.CreatorOwner)   = @{ Name = 'CREATOR OWNER'; AccountType = 'WellKnown' }
        ($sidOf.DomainAdmins)   = @{ Name = 'CONTOSO\Domain Admins'; AccountType = 'Group' }
        ($sidOf.Alice)          = @{ Name = 'CONTOSO\alice'; AccountType = 'User' }
        ($sidOf.Finance)        = @{ Name = 'CONTOSO\Finance'; AccountType = 'Group' }
    }
    # What Resolve-AccountSid would say. A SID it does not know is Unknown, as for a deleted account.
    $resolveAccount = {
        param([string] $Sid)
        $known = $account[$Sid]
        if ($known) {
            [pscustomobject]$known
        } else {
            [pscustomobject]@{ Name = $null; AccountType = 'Unknown' }
        }
    }.GetNewClosure()

    function New-Entry {
        param(
            [string] $Sid,
            [long] $Rights,
            [switch] $Deny,
            [switch] $Inherited,
            [string] $Inheritance = 'ContainerInherit, ObjectInherit',
            [string] $Propagation = 'None'
        )
        [pscustomobject]@{
            Sid              = $Sid
            AccessMask       = $Rights
            Type             = if ($Deny) { 'Deny' } else { 'Allow' }
            IsInherited      = [bool]$Inherited
            InheritanceFlags = $Inheritance
            PropagationFlags = $Propagation
        }
    }

    # A folder as Get-FolderSecurity returns it. Unless it is protected, it inherits what a share
    # usually gives: full control for administrators and SYSTEM, read for users.
    function New-TestFolder {
        param(
            [string] $Path = 'D:\Shares\Finance\Reports',
            [switch] $Protected,
            [object[]] $Entries = @()
        )
        $inherited = @(
            New-Entry -Sid $sidOf.Administrators -Rights $right.FullControl -Inherited:(-not $Protected)
            New-Entry -Sid $sidOf.System -Rights $right.FullControl -Inherited:(-not $Protected)
            New-Entry -Sid $sidOf.Users -Rights $right.ReadAndExecute -Inherited:(-not $Protected)
        )
        [pscustomobject]@{
            Path                 = $Path
            InheritanceProtected = [bool]$Protected
            Entries              = @($inherited) + @($Entries)
        }
    }

    # The findings of the rules for one folder.
    function Get-TestFinding {
        param(
            [pscustomobject] $Folder,
            [switch] $IsRoot,
            [string[]] $Allowed = @($sidOf.Administrators, $sidOf.System, $sidOf.CreatorOwner)
        )
        $parameters = @{ Folder = $Folder; IsRoot = [bool]$IsRoot; Allowed = $Allowed; Resolve = $resolveAccount }
        @(InModuleScope WinOpsAudit -Parameters $parameters {
                Get-FolderPermissionFinding -Folder $Folder -IsRoot:$IsRoot -AllowedFullControl $Allowed -ResolveAccount $Resolve
            })
    }
}

AfterAll {
    Remove-Module WinOpsAudit -ErrorAction Ignore
}

Describe 'Folder permission rules' {
    It 'finds nothing on a folder that only inherits' {
        Get-TestFinding -Folder (New-TestFolder) | Should -BeNullOrEmpty
    }

    It 'flags a folder that does not inherit from its parent (@acl-001)' {
        $findings = Get-TestFinding -Folder (New-TestFolder -Protected)
        $findings.Rule | Should -Be 'ACL-001'
        $findings[0].Identity | Should -BeNullOrEmpty
        $findings[0].Detail | Should -Match 'Inheritance is broken'
    }

    It 'does not flag a folder that inherits (@acl-001)' {
        Get-TestFinding -Folder (New-TestFolder -Entries (New-Entry -Sid $sidOf.Finance -Rights $right.Modify)) |
            Should -BeNullOrEmpty
    }

    It 'does not flag the audited root for not inheriting: a share usually starts there (@acl-001)' {
        Get-TestFinding -Folder (New-TestFolder -Protected) -IsRoot | Should -BeNullOrEmpty
    }

    It 'flags a user account given its own permission (@acl-002)' {
        $findings = Get-TestFinding -Folder (New-TestFolder -Entries (New-Entry -Sid $sidOf.Alice -Rights $right.Modify))
        $findings.Count | Should -Be 1
        $findings[0].Rule | Should -Be 'ACL-002'
        $findings[0].Identity | Should -Be 'CONTOSO\alice'
        $findings[0].Sid | Should -Be $sidOf.Alice
        $findings[0].AccountType | Should -Be 'User'
        $findings[0].Rights | Should -Be 'Modify'
        $findings[0].IsInherited | Should -BeFalse
        $findings[0].AppliesTo | Should -Be 'This folder, subfolders and files'
        $findings[0].Detail | Should -Match 'group instead'
    }

    It 'does not flag a group given its own permission (@acl-002)' {
        Get-TestFinding -Folder (New-TestFolder -Entries (New-Entry -Sid $sidOf.Finance -Rights $right.Modify)) |
            Should -BeNullOrEmpty
    }

    It 'does not flag a user permission on the folders that inherit it, only where it was set (@acl-002)' {
        $folder = New-TestFolder -Entries (New-Entry -Sid $sidOf.Alice -Rights $right.Modify -Inherited)
        Get-TestFinding -Folder $folder | Should -BeNullOrEmpty
    }

    It 'flags at the audited root a user permission inherited from above it, and says so (@acl-002)' {
        $folder = New-TestFolder -Entries (New-Entry -Sid $sidOf.Alice -Rights $right.Modify -Inherited)
        $findings = Get-TestFinding -Folder $folder -IsRoot
        $findings.Rule | Should -Be 'ACL-002'
        $findings[0].IsInherited | Should -BeTrue
        $findings[0].Detail | Should -Match 'Inherited from above the audited folder'
    }

    It 'never takes a SID it cannot look up for a user (@acl-002)' {
        Get-TestFinding -Folder (New-TestFolder -Entries (New-Entry -Sid $sidOf.Gone -Rights $right.Modify)) |
            Should -BeNullOrEmpty
    }

    It 'never takes <Name> for a user, whatever the lookup says (@acl-002)' -ForEach @(
        @{ Name = 'SYSTEM'; Sid = 'S-1-5-18' }
        @{ Name = 'CREATOR OWNER'; Sid = 'S-1-3-0' }
        @{ Name = 'BUILTIN\Users'; Sid = 'S-1-5-32-545' }
        @{ Name = 'NT SERVICE\TrustedInstaller'; Sid = 'S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464' }
    ) {
        $wrong = { [pscustomobject]@{ Name = 'Somebody'; AccountType = 'User' } }
        $parameters = @{ Folder = (New-TestFolder -Entries (New-Entry -Sid $Sid -Rights $right.Modify)); Resolve = $wrong }
        InModuleScope WinOpsAudit -Parameters $parameters {
            Get-FolderPermissionFinding -Folder $Folder -AllowedFullControl @() -ResolveAccount $Resolve
        } | Should -BeNullOrEmpty
    }

    It 'does not flag a deny entry, even for a user with full control (@acl-002, @acl-003)' {
        Get-TestFinding -Folder (New-TestFolder -Entries (New-Entry -Sid $sidOf.Alice -Rights $right.FullControl -Deny)) |
            Should -BeNullOrEmpty
    }

    It 'flags full control given to a group (@acl-003)' {
        $findings = Get-TestFinding -Folder (New-TestFolder -Entries (New-Entry -Sid $sidOf.Finance -Rights $right.FullControl))
        $findings.Count | Should -Be 1
        $findings[0].Rule | Should -Be 'ACL-003'
        $findings[0].Identity | Should -Be 'CONTOSO\Finance'
        $findings[0].Rights | Should -Be 'FullControl'
        $findings[0].Detail | Should -Match '^Full control'
    }

    It 'does not flag full control for administrators, SYSTEM, CREATOR OWNER or Domain Admins (@acl-003)' {
        $entries = @(
            New-Entry -Sid $sidOf.Administrators -Rights $right.FullControl
            New-Entry -Sid $sidOf.System -Rights $right.FullControl
            New-Entry -Sid $sidOf.CreatorOwner -Rights $right.GenericAll -Propagation InheritOnly
            New-Entry -Sid $sidOf.DomainAdmins -Rights $right.FullControl
        )
        Get-TestFinding -Folder (New-TestFolder -Entries $entries) | Should -BeNullOrEmpty
    }

    It 'does not flag modify (@acl-003)' {
        Get-TestFinding -Folder (New-TestFolder -Entries (New-Entry -Sid $sidOf.Finance -Rights $right.Modify)) |
            Should -BeNullOrEmpty
    }

    It 'flags full control written as a generic right (@acl-003)' {
        $findings = Get-TestFinding -Folder (New-TestFolder -Entries (New-Entry -Sid $sidOf.Finance -Rights $right.GenericAll))
        $findings.Rule | Should -Be 'ACL-003'
        $findings[0].Rights | Should -Be 'FullControl'
    }

    It 'flags the right to <Case> without full control (@acl-003)' -ForEach @(
        @{ Case = 'change the permissions'; Extra = 0x40000L; Rights = 'Modify, ChangePermissions'; Detail = '^It can change the permissions,' }
        @{ Case = 'take ownership'; Extra = 0x80000L; Rights = 'Modify, TakeOwnership'; Detail = '^It can take ownership' }
        @{ Case = 'do both'; Extra = 0xC0000L; Rights = 'Modify, ChangePermissions, TakeOwnership'; Detail = 'change the permissions and take ownership' }
    ) {
        $entry = New-Entry -Sid $sidOf.Finance -Rights ($right.Modify -bor $Extra)
        $findings = Get-TestFinding -Folder (New-TestFolder -Entries $entry)
        $findings.Rule | Should -Be 'ACL-003'
        $findings[0].Rights | Should -Be $Rights
        $findings[0].Detail | Should -Match $Detail
    }

    It 'says what an entry for the inside of the folder only applies to (@acl-003)' {
        $entry = New-Entry -Sid $sidOf.Finance -Rights $right.FullControl -Propagation InheritOnly
        $findings = Get-TestFinding -Folder (New-TestFolder -Entries $entry)
        $findings.Rule | Should -Be 'ACL-003'
        $findings[0].AppliesTo | Should -Be 'Subfolders and files only'
    }

    It 'flags a SID it cannot look up with full control, and shows the SID (@acl-003)' {
        $findings = Get-TestFinding -Folder (New-TestFolder -Entries (New-Entry -Sid $sidOf.Gone -Rights $right.FullControl))
        $findings.Rule | Should -Be 'ACL-003'
        $findings[0].Identity | Should -Be $sidOf.Gone
        $findings[0].AccountType | Should -Be 'Unknown'
    }

    It 'takes other identities that may have full control (@acl-003)' {
        $folder = New-TestFolder -Entries (New-Entry -Sid $sidOf.Finance -Rights $right.FullControl)
        Get-TestFinding -Folder $folder -Allowed $sidOf.Administrators, $sidOf.Finance | Should -BeNullOrEmpty
    }

    It 'gives a user with full control one finding per rule (@acl-002, @acl-003)' {
        $findings = Get-TestFinding -Folder (New-TestFolder -Entries (New-Entry -Sid $sidOf.Alice -Rights $right.FullControl))
        $findings.Rule | Sort-Object | Should -Be 'ACL-002', 'ACL-003'
    }
}

Describe 'Rights and paths as Windows writes them' {
    It 'writes <Mask> as <Text>' -ForEach @(
        @{ Mask = 0x1F01FFL; Text = 'FullControl' }
        @{ Mask = 0x1301BFL; Text = 'Modify' }
        @{ Mask = 0x1200A9L; Text = 'ReadAndExecute' }
        @{ Mask = 0x1701BFL; Text = 'Modify, ChangePermissions' }
        @{ Mask = 0x100000L; Text = 'Synchronize' }
        @{ Mask = 0x11F01FFL; Text = 'FullControl, 0x01000000' }
    ) {
        InModuleScope WinOpsAudit -Parameters @{ Mask = $Mask } { Format-FileSystemRight -Mask $Mask } |
            Should -Be $Text
    }

    It 'turns the generic right <Name> into the file rights it stands for' -ForEach @(
        @{ Name = 'GENERIC_ALL'; Mask = 0x10000000L; Expected = 0x1F01FFL }
        @{ Name = 'GENERIC_READ'; Mask = 0x80000000L; Expected = 0x120089L }
        @{ Name = 'GENERIC_READ and GENERIC_EXECUTE'; Mask = 0xA0000000L; Expected = 0x1200A9L }
        @{ Name = 'GENERIC_WRITE'; Mask = 0x40000000L; Expected = 0x120116L }
        @{ Name = 'none, on full control'; Mask = 0x1F01FFL; Expected = 0x1F01FFL }
    ) {
        InModuleScope WinOpsAudit -Parameters @{ Mask = $Mask } { Expand-GenericRight -Mask $Mask } |
            Should -Be $Expected
    }

    It 'says that <Inheritance> with <Propagation> applies to "<Text>"' -ForEach @(
        @{ Inheritance = 'None'; Propagation = 'None'; Text = 'This folder only' }
        @{ Inheritance = 'ContainerInherit, ObjectInherit'; Propagation = 'None'; Text = 'This folder, subfolders and files' }
        @{ Inheritance = 'ContainerInherit'; Propagation = 'None'; Text = 'This folder and subfolders' }
        @{ Inheritance = 'ObjectInherit'; Propagation = 'None'; Text = 'This folder and files' }
        @{ Inheritance = 'ContainerInherit, ObjectInherit'; Propagation = 'InheritOnly'; Text = 'Subfolders and files only' }
        @{ Inheritance = 'ContainerInherit'; Propagation = 'InheritOnly'; Text = 'Subfolders only' }
        @{ Inheritance = 'ObjectInherit'; Propagation = 'InheritOnly'; Text = 'Files only' }
        @{ Inheritance = 'ContainerInherit'; Propagation = 'NoPropagateInherit'; Text = 'This folder and subfolders, one level down only' }
    ) {
        $parameters = @{ Inheritance = $Inheritance; Propagation = $Propagation }
        InModuleScope WinOpsAudit -Parameters $parameters { Format-AppliesTo -InheritanceFlags $Inheritance -PropagationFlags $Propagation } |
            Should -Be $Text
    }

    It 'writes <Path> in the extended form' -ForEach @(
        @{ Path = 'D:\Shares\Finance'; Expected = '\\?\D:\Shares\Finance' }
        @{ Path = '\\fs01\Finance\Reports'; Expected = '\\?\UNC\fs01\Finance\Reports' }
        @{ Path = '\\?\D:\Shares'; Expected = '\\?\D:\Shares' }
    ) {
        InModuleScope WinOpsAudit -Parameters @{ Path = $Path } { ConvertTo-ExtendedPath -Path $Path } |
            Should -Be $Expected
    }

    It 'keeps a SID written as text, in capitals' {
        InModuleScope WinOpsAudit { ConvertTo-Sid -Identity 's-1-5-32-544' } | Should -Be 'S-1-5-32-544'
    }

    It 'lists hidden folders and links, and marks the links' {
        $folder = Join-Path $TestDrive 'Listing'
        $hidden = Join-Path $folder '.hidden'
        New-Item -ItemType Directory -Path $hidden -Force | Out-Null
        if ($IsWindows) {
            $item = Get-Item -LiteralPath $hidden -Force
            $item.Attributes = $item.Attributes -bor [System.IO.FileAttributes]::Hidden
        }
        $linkType = if ($IsWindows) { 'Junction' } else { 'SymbolicLink' }
        New-Item -ItemType $linkType -Path (Join-Path $folder 'link') -Target $hidden | Out-Null

        $listed = InModuleScope WinOpsAudit -Parameters @{ Folder = $folder } { Get-SubFolder -Path $Folder }
        $listed.Name | Sort-Object | Should -Be '.hidden', 'link'
        ($listed | Where-Object Name -EQ 'link').Attributes.HasFlag([System.IO.FileAttributes]::ReparsePoint) | Should -BeTrue
    }
}

Describe 'Get-WinOpsAuditFolderPermission (@cmdlet.folder-permission)' {
    BeforeAll {
        # A real tree, with made-up permissions for each folder, by name:
        #   Shares (root)            alice has Modify, inherited from above it
        #     Broken                 ACL-001
        #     Clean
        #     Link -> Outside        not followed; Outside would give ACL-001
        #     Locked                 its permissions cannot be read
        #       Visible              ACL-001: still walked
        #     People                 ACL-002 for alice
        #     Projects\Alpha\Deep    ACL-003 for Finance
        #     Sealed\Hidden          ACL-001
        $tree = Join-Path $TestDrive 'Shares'
        foreach ($name in 'Broken', 'Clean', 'Locked/Visible', 'People', 'Projects/Alpha/Deep', 'Sealed/Hidden') {
            New-Item -ItemType Directory -Path (Join-Path $tree $name) -Force | Out-Null
        }
        $outside = Join-Path $TestDrive 'Outside'
        New-Item -ItemType Directory -Path $outside | Out-Null
        $linkType = if ($IsWindows) { 'Junction' } else { 'SymbolicLink' }
        New-Item -ItemType $linkType -Path (Join-Path $tree 'Link') -Target $outside | Out-Null
        $root = (Resolve-Path -LiteralPath $tree).ProviderPath

        $folderOf = @{
            Shares  = New-TestFolder -Entries (New-Entry -Sid $sidOf.Alice -Rights $right.Modify -Inherited)
            Broken  = New-TestFolder -Protected
            Visible = New-TestFolder -Protected
            People  = New-TestFolder -Entries (New-Entry -Sid $sidOf.Alice -Rights $right.Modify)
            Deep    = New-TestFolder -Entries (New-Entry -Sid $sidOf.Finance -Rights $right.FullControl)
            Hidden  = New-TestFolder -Protected
            Outside = New-TestFolder -Protected
        }

        # The path of each finding, from the root, with / on any system.
        function Get-RelativePath {
            param([string] $Path)
            $relative = $Path.Substring($root.Length) -replace '\\', '/'
            if ($relative) { $relative } else { '/' }
        }
    }

    BeforeEach {
        Mock -ModuleName WinOpsAudit Test-WindowsHost { $true }
        Mock -ModuleName WinOpsAudit Resolve-AccountSid { & $resolveAccount $Sid }
        Mock -ModuleName WinOpsAudit Get-FolderSecurity {
            $name = Split-Path -Path $Path -Leaf
            if ($name -eq 'Locked') {
                throw [System.UnauthorizedAccessException]::new("Access to the path '$Path' is denied.")
            }
            $folder = $folderOf[$name]
            if (-not $folder) {
                $folder = New-TestFolder
            }
            [pscustomobject]@{ Path = $Path; InheritanceProtected = $folder.InheritanceProtected; Entries = $folder.Entries }
        }
    }

    It 'returns one object per finding, not text, folder by folder in name order' {
        $findings = @(Get-WinOpsAuditFolderPermission -Path $tree -ErrorAction SilentlyContinue)
        $findings[0].PSObject.TypeNames | Should -Contain 'WinOpsAudit.FolderPermissionFinding'
        $findings[0].PSObject.Properties.Name | Should -Be @(
            'ComputerName', 'Path', 'Rule', 'Severity', 'Identity', 'Sid', 'AccountType', 'Rights',
            'IsInherited', 'AppliesTo', 'Detail')
        $findings | ForEach-Object { "$(Get-RelativePath $_.Path) $($_.Rule)" } | Should -Be @(
            '/ ACL-002'
            '/Broken ACL-001'
            '/Locked/Visible ACL-001'
            '/People ACL-002'
            '/Projects/Alpha/Deep ACL-003'
            '/Sealed/Hidden ACL-001')
    }

    It 'gives each finding the severity of its rule and the name of the computer' {
        $findings = @(Get-WinOpsAuditFolderPermission -Path $tree -ErrorAction SilentlyContinue)
        ($findings | Where-Object Rule -EQ 'ACL-001')[0].Severity | Should -Be 'Low'
        ($findings | Where-Object Rule -EQ 'ACL-002')[0].Severity | Should -Be 'Medium'
        ($findings | Where-Object Rule -EQ 'ACL-003')[0].Severity | Should -Be 'Medium'
        $findings.ComputerName | Sort-Object -Unique | Should -Be ([Environment]::MachineName)
    }

    It 'goes on when the permissions of a folder cannot be read, and says which' {
        $output = Get-WinOpsAuditFolderPermission -Path $tree -ErrorAction Continue 2>&1
        $problems = @($output | Where-Object { $_ -is [System.Management.Automation.ErrorRecord] })
        $problems.Count | Should -Be 1
        $problems[0].CategoryInfo.Category | Should -Be 'PermissionDenied'
        Get-RelativePath $problems[0].TargetObject | Should -Be '/Locked'
        $problems[0].Exception.Message | Should -Match '^Could not read the permissions of .*Locked: Access to the path'
    }

    It 'goes on when a folder cannot be listed, and says which' {
        # Pester does not fall back to the real command when a filtered mock does not match, so
        # the default mock lists the folder as the real one does.
        Mock -ModuleName WinOpsAudit Get-SubFolder { @([System.IO.DirectoryInfo]::new($Path).GetDirectories()) }
        Mock -ModuleName WinOpsAudit Get-SubFolder -ParameterFilter { (Split-Path -Path $Path -Leaf) -eq 'Sealed' } {
            throw [System.UnauthorizedAccessException]::new("Access to the path '$Path' is denied.")
        }
        $output = Get-WinOpsAuditFolderPermission -Path $tree -ErrorAction Continue 2>&1
        $problems = @($output | Where-Object { $_ -is [System.Management.Automation.ErrorRecord] })
        $findings = @($output | Where-Object { $_ -isnot [System.Management.Automation.ErrorRecord] })
        $problems.TargetObject | ForEach-Object { Get-RelativePath $_ } | Should -Be '/Locked', '/Sealed'
        $problems[1].Exception.Message | Should -Match '^Could not list the folders inside .*Sealed:'
        $findings | ForEach-Object { Get-RelativePath $_.Path } | Should -Not -Contain '/Sealed/Hidden'
        $findings.Count | Should -Be 5
    }

    It 'does not follow junctions or symbolic links, and warns about each one' {
        $warnings = @(Get-WinOpsAuditFolderPermission -Path $tree -ErrorAction SilentlyContinue 3>&1 |
                Where-Object { $_ -is [System.Management.Automation.WarningRecord] })
        $warnings.Count | Should -Be 1
        $warnings[0].Message | Should -Match '^Skipped .*Link and everything inside it: it is a junction'
        Should -Invoke -ModuleName WinOpsAudit Get-FolderSecurity -Times 0 -Exactly -ParameterFilter {
            $Path -match 'Link|Outside'
        }
    }

    It 'goes <Depth> level(s) down with -Depth <Depth>' -ForEach @(
        @{ Depth = 0; Expected = @('/ ACL-002') }
        @{ Depth = 1; Expected = @('/ ACL-002', '/Broken ACL-001', '/People ACL-002') }
        @{ Depth = 2; Expected = @('/ ACL-002', '/Broken ACL-001', '/Locked/Visible ACL-001', '/People ACL-002', '/Sealed/Hidden ACL-001') }
    ) {
        $findings = @(Get-WinOpsAuditFolderPermission -Path $tree -Depth $Depth -ErrorAction SilentlyContinue)
        $findings | ForEach-Object { "$(Get-RelativePath $_.Path) $($_.Rule)" } | Should -Be $Expected
    }

    It 'looks up each account once, however many folders it is on' {
        Get-WinOpsAuditFolderPermission -Path $tree -ErrorAction SilentlyContinue | Out-Null
        Should -Invoke -ModuleName WinOpsAudit Resolve-AccountSid -Times 1 -Exactly -ParameterFilter { $Sid -eq $sidOf.Alice }
    }

    It 'lets administrators, SYSTEM, CREATOR OWNER, TrustedInstaller and Domain Admins have full control by default' {
        Mock -ModuleName WinOpsAudit Get-FolderSecurity {
            $entries = @(
                New-Entry -Sid $sidOf.Administrators -Rights $right.FullControl
                New-Entry -Sid $sidOf.System -Rights $right.FullControl
                New-Entry -Sid $sidOf.CreatorOwner -Rights $right.GenericAll -Propagation InheritOnly
                New-Entry -Sid 'S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464' -Rights $right.FullControl
                New-Entry -Sid $sidOf.DomainAdmins -Rights $right.FullControl
            )
            [pscustomobject]@{ Path = $Path; InheritanceProtected = $true; Entries = $entries }
        }
        Get-WinOpsAuditFolderPermission -Path $tree -Depth 0 -ErrorAction SilentlyContinue | Should -BeNullOrEmpty
    }

    It 'takes other identities that may have full control, by SID' {
        $findings = @(Get-WinOpsAuditFolderPermission -Path $tree -AllowedFullControl $sidOf.Finance -ErrorAction SilentlyContinue)
        $findings.Rule | Should -Not -Contain 'ACL-003'
    }

    It 'stops before reading anything when it does not know an account in -AllowedFullControl' {
        Mock -ModuleName WinOpsAudit ConvertTo-Sid { throw 'Some or all identity references could not be translated.' }
        { Get-WinOpsAuditFolderPermission -Path $tree -AllowedFullControl 'CONTOSO\nobody' } |
            Should -Throw -ErrorId 'UnknownAccount,Get-WinOpsAuditFolderPermission'
        Should -Invoke -ModuleName WinOpsAudit Get-FolderSecurity -Times 0 -Exactly
    }

    It 'takes folders from the pipeline, also as objects from Get-Item' {
        $findings = @(Get-Item -LiteralPath $tree, (Join-Path $tree 'People') |
                Get-WinOpsAuditFolderPermission -Depth 0 -ErrorAction SilentlyContinue)
        $findings | ForEach-Object { "$(Get-RelativePath $_.Path) $($_.Rule)" } | Should -Be '/ ACL-002', '/People ACL-002'
    }

    It 'writes an error for a path that is not a folder, and goes on with the rest' {
        $file = Join-Path $TestDrive 'notes.txt'
        Set-Content -LiteralPath $file -Value 'not a folder'
        $output = Get-WinOpsAuditFolderPermission -Path (Join-Path $TestDrive 'Nope'), $file, $tree -Depth 0 -ErrorAction Continue 2>&1
        $problems = @($output | Where-Object { $_ -is [System.Management.Automation.ErrorRecord] })
        $findings = @($output | Where-Object { $_ -isnot [System.Management.Automation.ErrorRecord] })
        $problems.Count | Should -Be 2
        $problems.CategoryInfo.Category | Sort-Object -Unique | Should -Be 'ObjectNotFound'
        $findings.Count | Should -Be 1
    }

    It 'can be exported, and shows a short table by default' {
        $csv = Get-WinOpsAuditFolderPermission -Path $tree -ErrorAction SilentlyContinue | ConvertTo-Csv
        $csv | Select-Object -Skip 1 | Should -Not -Match 'System\.Object\[\]|PSCustomObject|List`1'
        ($csv | ConvertFrom-Csv).Count | Should -Be 6
        $table = Get-WinOpsAuditFolderPermission -Path $tree -ErrorAction SilentlyContinue | Out-String -Width 300
        $table | Should -Match 'Rule\s+Identity\s+Rights\s+Path'
        $table | Should -Not -Match 'Detail'
    }

    It 'stops outside Windows before reading anything' {
        Mock -ModuleName WinOpsAudit Test-WindowsHost { $false }
        { Get-WinOpsAuditFolderPermission -Path $tree } | Should -Throw -ErrorId 'WindowsOnly,Get-WinOpsAuditFolderPermission'
        Should -Invoke -ModuleName WinOpsAudit Get-FolderSecurity -Times 0 -Exactly
    }
}

# Against real permissions: proves that Windows gives what the prepared folders above pretend.
Describe 'On a real Windows folder tree' -Skip:(-not $IsWindows) {
    BeforeAll {
        . (Join-Path $PSScriptRoot 'TestFolderTree.ps1')
        $tree = New-TestFolderTree -Path (Join-Path $TestDrive 'Real')
        $output = Get-WinOpsAuditFolderPermission -Path $tree.Root -ErrorAction Continue 2>&1
        $problems = @($output | Where-Object { $_ -is [System.Management.Automation.ErrorRecord] })
        $findings = @($output | Where-Object { $_ -isnot [System.Management.Automation.ErrorRecord] })
        $root = (Resolve-Path -LiteralPath $tree.Root).ProviderPath
        function Get-RelativePath {
            param([string] $Path)
            $Path.Substring($root.Length)
        }
    }

    AfterAll {
        Remove-TestFolderTree -Tree $tree
    }

    It 'finds each problem of the tree, and nothing else' {
        $deepest = Get-RelativePath $tree.Long
        $findings | ForEach-Object { "$(Get-RelativePath $_.Path) $($_.Rule)" } | Should -Be @(
            '\Broken ACL-001'
            '\GroupFull ACL-003'
            '\InheritOnly ACL-003'
            "$deepest ACL-001"
            '\Trailing \Inner ACL-001'
            '\UserDirect ACL-002')
    }

    It 'reads a folder more than 260 characters from the drive letter (@acl-001)' {
        $tree.Long.Length | Should -BeGreaterThan 260
        $findings.Path | Should -Contain $tree.Long
    }

    It 'flags the user running the tests, by SID, as a user (@acl-002)' {
        $user = $findings | Where-Object Rule -EQ 'ACL-002'
        $user.Sid | Should -Be $tree.Me
        $user.AccountType | Should -Be 'User'
        $user.Identity | Should -Match '\\'
        $user.Rights | Should -Be 'Modify'
    }

    It 'walks into a folder whose name ends in a space (@acl-001)' {
        $findings.Path | Should -Contain (Join-Path $tree.Root 'Trailing \Inner')
    }

    It 'flags full control for BUILTIN\Users by SID, whatever the language of Windows (@acl-003)' {
        $full = @($findings | Where-Object Rule -EQ 'ACL-003')
        $full.Sid | Sort-Object -Unique | Should -Be 'S-1-5-32-545'
        $full.AccountType | Sort-Object -Unique | Should -Be 'Group'
        $full.Rights | Sort-Object -Unique | Should -Be 'FullControl'
        ($full | Where-Object Path -Like '*InheritOnly').AppliesTo | Should -Be 'Subfolders and files only'
    }

    It 'reads generic rights as they are stored: generic all is full control, generic read is no finding (@acl-003)' {
        # InheritOnly holds GA and GR entries for BUILTIN\Users: only the first is a finding.
        $generic = @($findings | Where-Object Path -Like '*InheritOnly')
        $generic.Count | Should -Be 1
        $generic[0].Rights | Should -Be 'FullControl'
    }

    It 'does not follow the junction' {
        $findings.Path | Where-Object { $_ -like '*\Link*' } | Should -BeNullOrEmpty
    }

    It 'goes on when a folder cannot be listed, and says which' {
        $problems.Count | Should -Be 1
        $problems[0].CategoryInfo.Category | Should -Be 'PermissionDenied'
        Get-RelativePath $problems[0].TargetObject | Should -Be '\Locked'
        $findings.Path | Where-Object { $_ -like '*\Locked\*' } | Should -BeNullOrEmpty
    }

    It 'takes an account name in -AllowedFullControl, in the language of this Windows' {
        $users = ([System.Security.Principal.SecurityIdentifier]'S-1-5-32-545').Translate([System.Security.Principal.NTAccount]).Value
        $allowed = @(Get-WinOpsAuditFolderPermission -Path $tree.Root -AllowedFullControl $users -ErrorAction SilentlyContinue)
        $allowed.Rule | Should -Not -Contain 'ACL-003'
        $allowed.Count | Should -Be 4
    }
}
