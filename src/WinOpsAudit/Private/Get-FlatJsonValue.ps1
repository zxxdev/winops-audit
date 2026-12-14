function Get-FlatJsonValue {
    <#
    .SYNOPSIS
    Lists the values of a JSON element, one per property path.

    .DESCRIPTION
    Private helper for Read-ReportFile. Returns pairs of Path and Value. An object is walked
    down: {"Evidence":{"Group":"X"}} gives Evidence.Group = X. A list is one value, its compact
    JSON, so a list is compared as a whole. Text gives its text, null gives $null, and a number or
    true/false gives its JSON text (2, true), exactly as written.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [System.Text.Json.JsonElement] $Element,

        [AllowEmptyString()]
        [string] $Prefix = ''
    )

    if ($Element.ValueKind -eq 'Object') {
        $any = $false
        foreach ($property in $Element.EnumerateObject()) {
            $any = $true
            $path = if ($Prefix) { "$Prefix.$($property.Name)" } else { $property.Name }
            Get-FlatJsonValue -Element $property.Value -Prefix $path
        }
        # An empty object inside an item is a value of its own, so that it differs from a missing one.
        if (-not $any -and $Prefix) {
            [pscustomobject]@{ Path = $Prefix; Value = '{}' }
        }
        return
    }
    $value = switch ($Element.ValueKind) {
        'Array' { [System.Text.Json.JsonSerializer]::Serialize($Element, [System.Text.Json.JsonElement]) }
        'String' { $Element.GetString() }
        'Null' { $null }
        default { $Element.GetRawText() }
    }
    [pscustomobject]@{ Path = $Prefix; Value = $value }
}
