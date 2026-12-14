function Get-CimData {
    <#
    .SYNOPSIS
    Reads every instance of one CIM class, on this computer or through a CIM session.

    .DESCRIPTION
    Private helper: the only place the module calls Get-CimInstance. The tests replace it with
    prepared data, so the logic around it is tested on Linux too, where CIM does not exist. Any
    error stops: the caller decides whether that ends the cmdlet or only one part of it.
    #>
    [CmdletBinding()]
    [OutputType('Microsoft.Management.Infrastructure.CimInstance')]
    param(
        [Parameter(Mandatory)]
        [string] $ClassName,

        # Another computer, already connected. Without it, this computer.
        [Microsoft.Management.Infrastructure.CimSession] $CimSession
    )

    $query = @{ ClassName = $ClassName; ErrorAction = 'Stop' }
    if ($CimSession) {
        $query.CimSession = $CimSession
    }
    Get-CimInstance @query
}
