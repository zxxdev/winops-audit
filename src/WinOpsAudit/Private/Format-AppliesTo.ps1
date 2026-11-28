function Format-AppliesTo {
    <#
    .SYNOPSIS
    Says what a permission entry applies to, in the words of the Advanced Security dialog.

    .DESCRIPTION
    Private helper. An entry set on a folder can apply to the folder itself, to what is inside
    it, or to both, and maybe only one level down. An "inherit only" entry does not apply to
    the folder at all, only to what is inside: a finding must say so.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        # As FileSystemAccessRule.InheritanceFlags writes it: None, ContainerInherit, ObjectInherit.
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string] $InheritanceFlags,

        # As FileSystemAccessRule.PropagationFlags writes it: None, NoPropagateInherit, InheritOnly.
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string] $PropagationFlags
    )

    $subfolders = $InheritanceFlags -match 'ContainerInherit'
    $files = $InheritanceFlags -match 'ObjectInherit'
    $inheritOnly = $PropagationFlags -match 'InheritOnly'

    $text = switch ("$([int]$subfolders)$([int]$files)$([int]$inheritOnly)") {
        '000' { 'This folder only' }
        '110' { 'This folder, subfolders and files' }
        '100' { 'This folder and subfolders' }
        '010' { 'This folder and files' }
        '111' { 'Subfolders and files only' }
        '101' { 'Subfolders only' }
        '011' { 'Files only' }
        default { 'Nothing: inherit only, with nothing to inherit it' }
    }
    if (($subfolders -or $files) -and $PropagationFlags -match 'NoPropagateInherit') {
        $text += ', one level down only'
    }
    $text
}
