function Get-SubFolder {
    <#
    .SYNOPSIS
    Lists the folders directly inside one folder.

    .DESCRIPTION
    Private helper: the only place the module lists a folder, so the tests can make one fail.
    Hidden and system folders are included: the default of .NET would skip them, and an audit
    must see them. Junctions and symbolic links are listed too, with the ReparsePoint attribute,
    so the caller can say it skips them. Any error stops; the caller decides what to do.
    #>
    [CmdletBinding()]
    [OutputType([System.IO.DirectoryInfo])]
    param(
        # A full path, as Resolve-Path gives it.
        [Parameter(Mandatory)]
        [string] $Path
    )

    $options = [System.IO.EnumerationOptions]::new()
    $options.AttributesToSkip = [System.IO.FileAttributes]::None
    $options.IgnoreInaccessible = $false
    $options.RecurseSubdirectories = $false
    $folder = [System.IO.DirectoryInfo]::new($Path)
    # Read to the end here, so a folder that cannot be listed fails inside this call.
    foreach ($child in $folder.EnumerateDirectories('*', $options)) {
        $child
    }
}
