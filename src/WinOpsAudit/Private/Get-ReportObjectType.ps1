function Get-ReportObjectType {
    <#
    .SYNOPSIS
    Says which kind of report object this is: the first of its type names that Data/Reports.psd1
    knows, or nothing.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [AllowNull()]
        [object] $InputObject,

        [Parameter(Mandatory)]
        [hashtable] $Types
    )

    if ($null -eq $InputObject) {
        return
    }
    foreach ($name in $InputObject.PSObject.TypeNames) {
        if ($Types.ContainsKey($name)) {
            return $name
        }
    }
}
