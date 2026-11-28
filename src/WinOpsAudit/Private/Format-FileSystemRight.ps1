function Format-FileSystemRight {
    <#
    .SYNOPSIS
    Writes an access mask as the rights the Security tab shows: FullControl, Modify...

    .DESCRIPTION
    Private helper. Uses the names of FileSystemRights, leaves out Synchronize (it comes with
    almost every entry and the Security tab hides it too), and writes in hexadecimal any bit
    that has no name, so nothing is hidden. Generic rights must be expanded first.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [long] $Mask
    )

    $named = $Mask -band 0x1F01FFL
    $names = @(([System.Security.AccessControl.FileSystemRights][int]$named).ToString() -split ', ' |
            Where-Object { $_ -ne 'Synchronize' -and $_ -ne '0' })
    $other = $Mask -band (-bnot 0x1F01FFL) -band 0xFFFFFFFFL
    if ($other) {
        $names += '0x{0:X8}' -f $other
    }
    if (-not $names) {
        # Only Synchronize, or nothing at all.
        return ([System.Security.AccessControl.FileSystemRights][int]$named).ToString()
    }
    $names -join ', '
}
