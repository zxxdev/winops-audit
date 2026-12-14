function Group-ReportObject {
    <#
    .SYNOPSIS
    Puts the objects of a report into sections, one per kind of object.

    .DESCRIPTION
    Private helper. Each object goes to the section of its type name (WinOpsAudit.Certificate),
    the first one it has that Data/Reports.psd1 knows. Sections come in the order their first
    object came, and the objects keep their order inside. Objects of a kind the report layer does
    not know are not taken here: the caller checks with Get-ReportObjectType first.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]] $InputObject,

        [Parameter(Mandatory)]
        [hashtable] $Types
    )

    $sections = [ordered]@{}
    foreach ($object in $InputObject) {
        $type = Get-ReportObjectType -InputObject $object -Types $Types
        if (-not $type) {
            continue
        }
        if (-not $sections.Contains($type)) {
            $sections[$type] = [System.Collections.Generic.List[object]]::new()
        }
        $sections[$type].Add($object)
    }
    foreach ($type in $sections.Keys) {
        [pscustomobject]@{
            Type  = $type
            Title = $Types[$type].Title
            Items = $sections[$type].ToArray()
        }
    }
}
