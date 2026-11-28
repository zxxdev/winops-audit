# A small folder tree with known permission problems, made on Windows for the tests and for the
# example in the README (the CI builds it and prints the audit). Everything is made under the
# path given and nothing outside it is touched.
#
#   <Path>\Shares                      root: does not inherit, as a share usually does not
#            Broken                    ACL-001: inheritance broken
#            Clean                     nothing to report
#            GroupFull                 ACL-003: full control for BUILTIN\Users
#            InheritOnly               ACL-003: generic all for BUILTIN\Users, inside only;
#                                      generic read too, which is no finding
#            Link -> <Path>\Outside    a junction: not followed (Outside has a finding)
#            Locked\Inner              Locked cannot be listed; Inner (ACL-001) is never seen
#            Long\...\Deepest          ACL-001, over 260 characters from the drive letter
#            "Trailing "\Inner         ACL-001, inside a folder whose name ends in a space
#            UserDirect                ACL-002: Modify for the user running the tests

function New-TestFolderTree {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
        Justification = 'Test helper: makes folders under the test drive only.')]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $Path
    )

    $me = [System.Security.Principal.WindowsIdentity]::GetCurrent().User
    $users = [System.Security.Principal.SecurityIdentifier]::new('S-1-5-32-545')
    $administrators = [System.Security.Principal.SecurityIdentifier]::new('S-1-5-32-544')
    $system = [System.Security.Principal.SecurityIdentifier]::new('S-1-5-18')

    $root = Join-Path $Path 'Shares'
    $outside = Join-Path $Path 'Outside'
    $long = Join-Path $root 'Long'
    foreach ($level in 1..6) {
        $long = Join-Path $long "A folder with a long name, level $level of six"
    }

    # The root first, so every folder made inside it inherits from it: administrators and
    # SYSTEM with full control, users with modify (so the tests can make the folders below).
    New-TestDirectory -Path $root
    Edit-TestFolderAcl -Path $root -Change {
        param($security)
        $security.SetAccessRuleProtection($true, $false)
        $security.AddAccessRule((New-TestAccessRule -Sid $administrators -Rights FullControl))
        $security.AddAccessRule((New-TestAccessRule -Sid $system -Rights FullControl))
        $security.AddAccessRule((New-TestAccessRule -Sid $users -Rights Modify))
    }
    foreach ($name in 'Broken', 'Clean', 'GroupFull', 'InheritOnly', 'Locked\Inner', 'Trailing \Inner', 'UserDirect') {
        New-TestDirectory -Path (Join-Path $root $name)
    }
    New-TestDirectory -Path $long
    New-TestDirectory -Path $outside

    $protect = { param($security) $security.SetAccessRuleProtection($true, $true) }
    Edit-TestFolderAcl -Path (Join-Path $root 'Broken') -Change $protect
    Edit-TestFolderAcl -Path (Join-Path $root 'Locked\Inner') -Change $protect
    Edit-TestFolderAcl -Path (Join-Path $root 'Trailing \Inner') -Change $protect
    Edit-TestFolderAcl -Path $long -Change $protect
    Edit-TestFolderAcl -Path $outside -Change $protect
    Edit-TestFolderAcl -Path (Join-Path $root 'UserDirect') -Change {
        param($security)
        $security.AddAccessRule((New-TestAccessRule -Sid $me -Rights Modify))
    }
    Edit-TestFolderAcl -Path (Join-Path $root 'GroupFull') -Change {
        param($security)
        $security.AddAccessRule((New-TestAccessRule -Sid $users -Rights FullControl))
    }
    # In SDDL, because FileSystemAccessRule refuses generic rights: GA (generic all) and GR
    # (generic read, 0x80000000, a negative number for FileSystemRights), for the inside only.
    # Windows keeps inherit-only entries generic, so the reader sees them as they are.
    Edit-TestFolderAcl -Path (Join-Path $root 'InheritOnly') -Change {
        param($security)
        $sddl = $security.GetSecurityDescriptorSddlForm('Access')
        $security.SetSecurityDescriptorSddlForm(($sddl -replace '^(D:[A-Z]*)', '$1(A;OICIIO;GA;;;BU)(A;OICIIO;GR;;;BU)'), 'Access')
    }
    # Last, because nobody can make anything inside it afterwards: the user running the tests
    # can read its permissions (as the owner) but cannot list it.
    Edit-TestFolderAcl -Path (Join-Path $root 'Locked') -Change {
        param($security)
        $security.AddAccessRule((New-TestAccessRule -Sid $me -Rights ListDirectory -Inheritance None -Type Deny))
    }
    New-Item -ItemType Junction -Path (Join-Path $root 'Link') -Target $outside | Out-Null

    [pscustomobject]@{
        Root    = $root
        Outside = $outside
        Long    = $long
        Me      = $me.Value
    }
}

function Remove-TestFolderTree {
    # Lifts the deny entry on Locked and deletes the tree, the long branch included.
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
        Justification = 'Test helper: deletes only the tree New-TestFolderTree made.')]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [pscustomobject] $Tree
    )

    $me = [System.Security.Principal.SecurityIdentifier]::new($Tree.Me)
    Edit-TestFolderAcl -Path (Join-Path $Tree.Root 'Locked') -Change {
        param($security)
        $security.RemoveAccessRuleAll(
            [System.Security.AccessControl.FileSystemAccessRule]::new($me, 'ListDirectory', 'Deny'))
    }
    [System.IO.Directory]::Delete('\\?\' + (Join-Path $Tree.Root 'Link'))
    [System.IO.Directory]::Delete('\\?\' + $Tree.Root, $true)
    [System.IO.Directory]::Delete('\\?\' + $Tree.Outside, $true)
}

function New-TestDirectory {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
        Justification = 'Test helper: makes a folder under the test drive only.')]
    [CmdletBinding()]
    param([Parameter(Mandatory)] [string] $Path)
    # The extended form (\\?\) lets the long branch go past 260 characters.
    [System.IO.Directory]::CreateDirectory('\\?\' + $Path) | Out-Null
}

function Edit-TestFolderAcl {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [string] $Path,
        [Parameter(Mandatory)] [scriptblock] $Change
    )
    # Only the access list is read and written back: not the owner.
    $folder = [System.IO.DirectoryInfo]::new('\\?\' + $Path)
    $security = [System.IO.FileSystemAclExtensions]::GetAccessControl(
        $folder, [System.Security.AccessControl.AccessControlSections]::Access)
    & $Change $security
    [System.IO.FileSystemAclExtensions]::SetAccessControl($folder, $security)
}

function New-TestAccessRule {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
        Justification = 'Makes an object in memory; changes nothing on the system.')]
    [CmdletBinding()]
    [OutputType([System.Security.AccessControl.FileSystemAccessRule])]
    param(
        [Parameter(Mandatory)] [System.Security.Principal.SecurityIdentifier] $Sid,
        [Parameter(Mandatory)] [System.Security.AccessControl.FileSystemRights] $Rights,
        [System.Security.AccessControl.InheritanceFlags] $Inheritance = 'ContainerInherit, ObjectInherit',
        [System.Security.AccessControl.PropagationFlags] $Propagation = 'None',
        [System.Security.AccessControl.AccessControlType] $Type = 'Allow'
    )
    [System.Security.AccessControl.FileSystemAccessRule]::new($Sid, $Rights, $Inheritance, $Propagation, $Type)
}
