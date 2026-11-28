function Get-FolderSecurity {
    <#
    .SYNOPSIS
    Reads the permissions (the access list, or DACL) of one folder as a plain object.

    .DESCRIPTION
    Private helper, Windows only, and the only place the module reads permissions. It asks
    Windows for the access list alone: not the owner, and not the audit list, which would need
    a privilege. Each entry comes out with its identity as a SID, never as a name (names are
    translated on a Windows in another language), and its rights as the raw number, which can
    hold generic rights that have no name. So the rules can judge it on any system, and the
    tests replace this helper with prepared folders. Any error stops; the caller decides what
    to do.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        # A full path, as Resolve-Path gives it.
        [Parameter(Mandatory)]
        [string] $Path
    )

    $folder = [System.IO.DirectoryInfo]::new((ConvertTo-ExtendedPath -Path $Path))
    $security = [System.IO.FileSystemAclExtensions]::GetAccessControl(
        $folder, [System.Security.AccessControl.AccessControlSections]::Access)
    $rules = $security.GetAccessRules($true, $true, [System.Security.Principal.SecurityIdentifier])

    $entries = foreach ($rule in $rules) {
        [pscustomobject]@{
            Sid              = $rule.IdentityReference.Value
            # FileSystemRights is a signed number: GENERIC_READ (0x80000000) comes out negative.
            AccessMask       = [long][int]$rule.FileSystemRights -band 0xFFFFFFFFL
            Type             = [string]$rule.AccessControlType
            IsInherited      = $rule.IsInherited
            InheritanceFlags = [string]$rule.InheritanceFlags
            PropagationFlags = [string]$rule.PropagationFlags
        }
    }

    [pscustomobject]@{
        Path                 = $Path
        InheritanceProtected = $security.AreAccessRulesProtected
        Entries              = @($entries)
    }
}
