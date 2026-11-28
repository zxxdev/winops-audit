function Expand-GenericRight {
    <#
    .SYNOPSIS
    Turns the generic rights of an access mask into the file rights they stand for.

    .DESCRIPTION
    Private helper. An entry can store "generic all" (0x10000000) instead of full control
    (0x1F01FF); Windows maps it when it checks access, and FileSystemRights has no name for it.
    Without this step, full control written that way would not be seen. The mapping is the one
    Windows uses for files and folders (FILE_GENERIC_READ and the rest).
    #>
    [CmdletBinding()]
    [OutputType([long])]
    param(
        [Parameter(Mandatory)]
        [long] $Mask
    )

    $expanded = $Mask -band 0x0FFFFFFFL
    if ($Mask -band 0x80000000L) {
        # GENERIC_READ: FILE_GENERIC_READ.
        $expanded = $expanded -bor 0x120089L
    }
    if ($Mask -band 0x40000000L) {
        # GENERIC_WRITE: FILE_GENERIC_WRITE.
        $expanded = $expanded -bor 0x120116L
    }
    if ($Mask -band 0x20000000L) {
        # GENERIC_EXECUTE: FILE_GENERIC_EXECUTE.
        $expanded = $expanded -bor 0x1200A0L
    }
    if ($Mask -band 0x10000000L) {
        # GENERIC_ALL: FILE_ALL_ACCESS, which is full control.
        $expanded = $expanded -bor 0x1F01FFL
    }
    $expanded
}
