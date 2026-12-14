function Read-ReportFile {
    <#
    .SYNOPSIS
    Reads a JSON report written by Export-WinOpsAuditReport, for the comparison.

    .DESCRIPTION
    Private helper. Returns when the report was made and, for each section in its order, the
    items: each one as a flat list of values by property path (Evidence.Group), to compare, and as
    an object, to show.

    The file is read with System.Text.Json, not ConvertFrom-Json: ConvertFrom-Json turns text that
    looks like a date into a date in the local time zone, and the comparison must see exactly the
    text the report holds. A list is compared as a whole, as compact JSON.

    Throws, with a clear message, for a file that is not valid JSON, is not a WinOpsAudit report,
    or comes from a newer version of the format.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [string] $Path
    )

    $text = [System.IO.File]::ReadAllText($Path)
    try {
        $document = [System.Text.Json.JsonDocument]::Parse($text)
    } catch {
        throw "'$Path' is not valid JSON: $($_.Exception.InnerException.Message ?? $_.Exception.Message)"
    }
    try {
        $root = $document.RootElement
        $format = $null
        $version = $null
        $sectionsElement = $null
        if ($root.ValueKind -eq 'Object') {
            $property = [System.Text.Json.JsonElement]::new()
            if ($root.TryGetProperty('format', [ref] $property) -and $property.ValueKind -eq 'String') { $format = $property.GetString() }
            if ($root.TryGetProperty('version', [ref] $property) -and $property.ValueKind -eq 'Number') { $version = $property.GetRawText() }
            if ($root.TryGetProperty('sections', [ref] $property) -and $property.ValueKind -eq 'Array') { $sectionsElement = $property }
        }
        if ($format -ne 'WinOpsAudit.Report' -or -not $version -or -not $sectionsElement) {
            throw "'$Path' is not a WinOpsAudit report: make one with Export-WinOpsAuditReport and a .json file."
        }
        if ($version -ne '1') {
            throw "'$Path' is a report of version $version; this WinOpsAudit reads version 1. Update the module to compare it."
        }
        $createdAt = $null
        if ($root.TryGetProperty('createdAt', [ref] $property) -and $property.ValueKind -eq 'String') {
            $parsed = [datetime]::MinValue
            if ([datetime]::TryParse($property.GetString(), [cultureinfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind, [ref] $parsed)) {
                $createdAt = $parsed
            }
        }

        $sections = [ordered]@{}
        foreach ($section in $sectionsElement.EnumerateArray()) {
            $type = $null
            $items = $null
            if ($section.ValueKind -eq 'Object') {
                if ($section.TryGetProperty('type', [ref] $property) -and $property.ValueKind -eq 'String') { $type = $property.GetString() }
                if ($section.TryGetProperty('items', [ref] $property) -and $property.ValueKind -eq 'Array') { $items = $property }
            }
            if (-not $type -or $null -eq $items) {
                throw "'$Path' has a section without a type or a list of items: the file was changed by hand, or is damaged."
            }
            if (-not $sections.Contains($type)) {
                $sections[$type] = [System.Collections.Generic.List[object]]::new()
            }
            foreach ($item in $items.EnumerateArray()) {
                $flat = [ordered]@{}
                foreach ($pair in Get-FlatJsonValue -Element $item) {
                    $flat[$pair.Path] = $pair.Value
                }
                $sections[$type].Add([pscustomobject]@{
                        Flat   = $flat
                        Object = ConvertFrom-Json -InputObject $item.GetRawText()
                    })
            }
        }
        [pscustomobject]@{
            Path      = $Path
            CreatedAt = $createdAt
            Sections  = $sections
        }
    } finally {
        $document.Dispose()
    }
}
