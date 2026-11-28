function ConvertTo-ExtendedPath {
    <#
    .SYNOPSIS
    Writes a Windows path in its extended form (\\?\C:\... or \\?\UNC\server\share\...).

    .DESCRIPTION
    Private helper. Some Windows calls under .NET, such as the one that reads a security
    descriptor by name, stop at 260 characters unless the path says it is an extended one.
    With the prefix, a folder deep in a share is read like any other. The path must already be
    full: an extended path is not normalized by Windows.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [string] $Path
    )

    if ($Path.StartsWith('\\?\') -or $Path.StartsWith('\\.\')) {
        return $Path
    }
    if ($Path.StartsWith('\\')) {
        return '\\?\UNC\' + $Path.Substring(2)
    }
    '\\?\' + $Path
}
