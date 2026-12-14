function ConvertTo-ReportValue {
    <#
    .SYNOPSIS
    Turns a value from an audit object into plain data a report can write: text, numbers,
    true/false, lists and ordered dictionaries.

    .DESCRIPTION
    Private helper. The same rules for every format, so the JSON, the CSV and the comparison see
    the same value:

    - Dates become text in UTC, in the round-trip format (2026-12-14T09:30:00.0000000Z), so two
      runs made in different time zones compare equal. A date with no zone is taken as local
      time, as PowerShell does.
    - Objects (Evidence, an account) and dictionaries become ordered dictionaries, keeping the
      order of their properties.
    - Lists stay lists, with each element converted.
    - Text, numbers and true/false stay as they are; anything else (an enumeration, a version, a
      SID) becomes its text.
    #>
    [CmdletBinding()]
    [OutputType([object], [System.Collections.Specialized.OrderedDictionary], [object[]])]
    param(
        [Parameter(Mandatory)]
        [AllowNull()]
        [AllowEmptyString()]
        [object] $Value
    )

    if ($null -eq $Value) {
        return $null
    }
    if ($Value -is [string]) {
        return $Value
    }
    if ($Value -is [datetime]) {
        return $Value.ToUniversalTime().ToString('o', [cultureinfo]::InvariantCulture)
    }
    if ($Value -is [datetimeoffset]) {
        return $Value.UtcDateTime.ToString('o', [cultureinfo]::InvariantCulture)
    }
    if ($Value -is [bool] -or $Value -is [decimal] -or ($Value -is [System.ValueType] -and $Value.GetType().IsPrimitive)) {
        return $Value
    }
    if ($Value -is [System.Collections.IDictionary]) {
        $result = [ordered]@{}
        foreach ($key in $Value.Keys) {
            $result["$key"] = ConvertTo-ReportValue -Value $Value[$key]
        }
        return $result
    }
    if ($Value -is [System.Management.Automation.PSCustomObject]) {
        $result = [ordered]@{}
        foreach ($property in $Value.PSObject.Properties) {
            $result[$property.Name] = ConvertTo-ReportValue -Value $property.Value
        }
        return $result
    }
    if ($Value -is [System.Collections.IEnumerable]) {
        $list = [System.Collections.Generic.List[object]]::new()
        foreach ($element in $Value) {
            $list.Add((ConvertTo-ReportValue -Value $element))
        }
        # The comma keeps a list of one, or of none, a list: PowerShell would unroll it.
        return , $list.ToArray()
    }
    $Value.ToString()
}
