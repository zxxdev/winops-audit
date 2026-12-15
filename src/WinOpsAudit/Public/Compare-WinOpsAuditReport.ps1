function Compare-WinOpsAuditReport {
    # The help is written in docs/commands/WinOpsAudit/Compare-WinOpsAuditReport.md and built into
    # this file by ./build.ps1 -Task Help.
    # .ExternalHelp WinOpsAudit-help.xml
    [CmdletBinding(HelpUri = 'https://github.com/zxxdev/winops-audit/blob/main/docs/commands/WinOpsAudit/Compare-WinOpsAuditReport.md')]
    [OutputType('WinOpsAudit.ReportChange')]
    param(
        [Parameter(Mandatory, Position = 0)]
        [ValidateNotNullOrEmpty()]
        [string] $ReferencePath,

        [Parameter(Mandatory, Position = 1)]
        [ValidateNotNullOrEmpty()]
        [string] $DifferencePath
    )

    $types = Get-ReportData
    $reports = foreach ($path in $ReferencePath, $DifferencePath) {
        $file = $PSCmdlet.GetUnresolvedProviderPathFromPSPath($path)
        if (-not [System.IO.File]::Exists($file)) {
            $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new(
                    [System.IO.FileNotFoundException]::new("The report '$file' does not exist."), 'ReportNotFound',
                    [System.Management.Automation.ErrorCategory]::ObjectNotFound, $file))
        }
        try {
            Read-ReportFile -Path $file
        } catch {
            $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new(
                    [System.IO.InvalidDataException]::new($_.Exception.Message), 'NotAReport',
                    [System.Management.Automation.ErrorCategory]::InvalidData, $file))
        }
    }
    $reference, $difference = $reports

    # The kinds in the order of the newer report, then those only in the older one.
    $kinds = @($difference.Sections.Keys) + @($reference.Sections.Keys | Where-Object { -not $difference.Sections.Contains($_) })
    foreach ($kind in $kinds) {
        if (-not $types.ContainsKey($kind)) {
            Write-Warning "Section '$kind' is not a kind of object this version of WinOpsAudit knows: it is left out of the comparison."
            continue
        }
        $old = if ($reference.Sections.Contains($kind)) { $reference.Sections[$kind] } else { @() }
        $new = if ($difference.Sections.Contains($kind)) { $difference.Sections[$kind] } else { @() }
        if (-not $reference.Sections.Contains($kind)) {
            Write-Warning "$($types[$kind].Title): only in the newer report, so all $(@($new).Count) are shown as added. Compare reports made by the same commands."
        } elseif (-not $difference.Sections.Contains($kind)) {
            Write-Warning "$($types[$kind].Title): only in the older report, so all $(@($old).Count) are shown as removed. Compare reports made by the same commands."
        }

        $rule = $types[$kind]
        $keyOf = {
            param($item)
            ($rule.Key | ForEach-Object { [string]$item.Flat[$_] }) -join ' | '
        }
        $isIgnored = {
            param([string] $path)
            foreach ($name in $rule.Ignore) {
                if ($path -eq $name -or $path.StartsWith("$name.", [System.StringComparison]::Ordinal)) {
                    return $true
                }
            }
            $false
        }

        # The older items by key, in their order. The same key twice (two entries for one
        # account on one folder) is matched in order: the first with the first.
        $waiting = [System.Collections.Generic.Dictionary[string, System.Collections.Generic.Queue[object]]]::new([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($item in $old) {
            $key = & $keyOf $item
            if (-not $waiting.ContainsKey($key)) {
                $waiting[$key] = [System.Collections.Generic.Queue[object]]::new()
            }
            $waiting[$key].Enqueue($item)
        }
        $seen = [System.Collections.Generic.Dictionary[string, int]]::new([System.StringComparer]::OrdinalIgnoreCase)
        $label = {
            param($key)
            $count = 0
            [void]$seen.TryGetValue($key, [ref] $count)
            $seen[$key] = ++$count
            if ($count -gt 1) { "$key (#$count)" } else { $key }
        }

        $changes = [System.Collections.Generic.List[object]]::new()
        foreach ($item in $new) {
            $key = & $keyOf $item
            if ($waiting.ContainsKey($key) -and $waiting[$key].Count -gt 0) {
                $before = $waiting[$key].Dequeue()
                $paths = @($before.Flat.Keys) + @($item.Flat.Keys | Where-Object { -not $before.Flat.Contains($_) })
                $differences = foreach ($path in $paths) {
                    if (& $isIgnored $path) {
                        continue
                    }
                    $was = $before.Flat[$path]
                    $is = $item.Flat[$path]
                    if (-not [string]::Equals($was, $is, [System.StringComparison]::Ordinal)) {
                        [pscustomobject]@{ Property = $path; Before = $was; After = $is }
                    }
                }
                $name = & $label $key
                if ($differences) {
                    $changes.Add((ConvertTo-ReportChange -Change Changed -Type $kind -Rule $rule -Key $name -Item $item -Difference @($differences)))
                }
            } else {
                $changes.Add((ConvertTo-ReportChange -Change Added -Type $kind -Rule $rule -Key (& $label $key) -Item $item))
            }
        }
        foreach ($queue in $waiting.GetEnumerator()) {
            foreach ($item in $queue.Value) {
                $changes.Add((ConvertTo-ReportChange -Change Removed -Type $kind -Rule $rule -Key (& $label $queue.Key) -Item $item))
            }
        }

        foreach ($change in $changes | Sort-Object -Stable -Property Key) {
            $change.ReferenceCreatedAt = $reference.CreatedAt
            $change.DifferenceCreatedAt = $difference.CreatedAt
            $change
        }
    }
}
