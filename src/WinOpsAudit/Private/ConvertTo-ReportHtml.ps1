function ConvertTo-ReportHtml {
    <#
    .SYNOPSIS
    Writes the report as one HTML page: totals, a summary, then a table per kind of object.

    .DESCRIPTION
    Private helper: builds the text and writes no file.

    The page is made to be opened from an e-mail or a shared folder, so:
    - It is one file: the styles are inside, there are no images, fonts or anything else to load.
    - It runs nothing: there is no script, and its Content-Security-Policy allows only its own
      style block, by hash. A value from an audited system that looks like HTML or a script
      (an account name can be anything) is shown as text: every value is encoded.
    - It reads in light and dark mode, and on a narrow screen a wide table scrolls on its own.

    What is serious comes first: the rows are sorted by change, then severity or status, then rule
    and name. The colour of a change depends on the kind of object (Changes in
    Data/Reports.psd1): a finding that appears is red and one that goes is green, while software
    or a certificate that appears is neither, and stays neutral. A change is drawn as an outline
    with a sign (+, -, ~), so it never looks like a severity and never relies on colour alone.

    The tables show the columns Data/Reports.psd1 lists for each kind; the JSON and CSV reports
    keep every property.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        # Sections from Group-ReportObject: Type, Title and Items.
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]] $Section,

        # From Get-ReportData.
        [Parameter(Mandatory)]
        [hashtable] $Types,

        # Column headings by property name, from Get-ReportData -Labels.
        [Parameter(Mandatory)]
        [hashtable] $Labels,

        # Rule titles by rule id, shown when the pointer rests on a rule id.
        [Parameter(Mandatory)]
        [hashtable] $RuleTitles,

        [Parameter(Mandatory)]
        [string] $Title,

        [Parameter(Mandatory)]
        [datetime] $CreatedAt,

        [Parameter(Mandatory)]
        [string] $ModuleVersion
    )

    # The colour of a severity or a status. Values not listed are neutral.
    $tone = @{
        High = 'high'; Expired = 'high'; Error = 'high'
        Medium = 'medium'; Expiring = 'medium'; NotYetValid = 'medium'
        AccessDenied = 'medium'; NoResponse = 'medium'; TimedOut = 'medium'
        Low = 'low'
        Valid = 'ok'; Available = 'ok'; Ok = 'ok'
    }
    # The columns shown as tags; the totals and the summary count the first one a section has.
    $tagColumns = 'Change', 'Severity', 'Status'
    $changeOrder = 'Added', 'Changed', 'Removed'
    $valueOrder = 'High', 'Medium', 'Low', 'Info', 'Expired', 'Expiring', 'NotYetValid', 'Valid', 'Available', 'Planned',
    'Error', 'AccessDenied', 'NoResponse', 'TimedOut', 'Ok'

    $css = @'
:root{color-scheme:light dark;--bg:#fff;--fg:#1f2328;--muted:#59636e;--line:#d1d9e0;--head:#f6f8fa;--link:#0969da;
--high-bg:#ffebe9;--high-fg:#a40e26;--medium-bg:#fff8c5;--medium-fg:#7d4e00;--low-bg:#ddf4ff;--low-fg:#0550ae;
--ok-bg:#dafbe1;--ok-fg:#116329;--none-bg:#eff2f5;--none-fg:#454c54}
@media (prefers-color-scheme:dark){:root{--bg:#0d1117;--fg:#e6edf3;--muted:#9198a1;--line:#3d444d;--head:#151b23;--link:#4493f8;
--high-bg:#3c1418;--high-fg:#ff9492;--medium-bg:#3a2d0c;--medium-fg:#e3b341;--low-bg:#0c2d4d;--low-fg:#79c0ff;
--ok-bg:#0f2e1a;--ok-fg:#56d364;--none-bg:#262c36;--none-fg:#b7bdc8}}
*{box-sizing:border-box}
body{margin:0;background:var(--bg);color:var(--fg);font:14px/1.5 system-ui,-apple-system,"Segoe UI",Roboto,"Helvetica Neue",Arial,sans-serif}
header,main,footer{max-width:1280px;margin:0 auto;padding:0 24px}
@media (max-width:600px){header,main,footer{padding:0 16px}}
h1{font-size:24px;line-height:1.25;margin:32px 0 4px}
h2{font-size:18px;line-height:1.3;margin:32px 0 8px}
p{margin:0 0 8px}
.meta,footer{color:var(--muted)}
footer{margin-top:40px;padding-bottom:32px;font-size:12px}
a{color:var(--link)}
abbr{text-decoration:underline dotted;cursor:help;white-space:nowrap}
.totals{display:flex;flex-wrap:wrap;gap:8px;margin:16px 0 0}
.total{border:1px solid var(--line);border-left:4px solid var(--none-fg);border-radius:6px;padding:8px 16px;min-width:112px}
.total b{display:block;font-size:24px;line-height:32px;font-variant-numeric:tabular-nums}
.total span{font-size:12px;color:var(--muted)}
.total.tone-high{border-left-color:var(--high-fg)}
.total.tone-medium{border-left-color:var(--medium-fg)}
.total.tone-low{border-left-color:var(--low-fg)}
.total.tone-ok{border-left-color:var(--ok-fg)}
.scroll{overflow-x:auto;border:1px solid var(--line);border-radius:6px}
table{border-collapse:collapse;width:100%}
th,td{text-align:left;vertical-align:top;padding:8px 12px;border-bottom:1px solid var(--line)}
th{background:var(--head);font-weight:600;white-space:nowrap}
tbody tr:last-child td{border-bottom:0}
tbody tr:hover td{background:var(--head)}
td.num,th.num{text-align:right;font-variant-numeric:tabular-nums}
td.wrap{min-width:24ch}
td.nw{white-space:nowrap}
.tag{display:inline-block;margin:2px 4px 2px 0;padding:0 8px;border-radius:999px;font-size:12px;font-weight:600;line-height:20px;white-space:nowrap;background:var(--none-bg);color:var(--none-fg)}
.tag.tone-high{background:var(--high-bg);color:var(--high-fg)}
.tag.tone-medium{background:var(--medium-bg);color:var(--medium-fg)}
.tag.tone-low{background:var(--low-bg);color:var(--low-fg)}
.tag.tone-ok{background:var(--ok-bg);color:var(--ok-fg)}
.tag.chg{background:transparent;border:1px solid currentColor;line-height:18px}
.tag.chg-added::before{content:"+\00a0"}
.tag.chg-removed::before{content:"\2212\00a0"}
.tag.chg-changed::before{content:"~\00a0"}
.total.chg-added span::before{content:"+\00a0"}
.total.chg-removed span::before{content:"\2212\00a0"}
.total.chg-changed span::before{content:"~\00a0"}
.empty{color:var(--muted);font-style:italic}
@media print{.tag,.total{-webkit-print-color-adjust:exact;print-color-adjust:exact}}
'@ -replace "`r`n", "`n"
    $hash = [System.Convert]::ToBase64String(
        [System.Security.Cryptography.SHA256]::HashData([System.Text.Encoding]::UTF8.GetBytes($css)))

    $encode = { param($text) [System.Net.WebUtility]::HtmlEncode([string]$text) }
    $rank = {
        param($order, $value)
        $index = [array]::IndexOf($order, [string]$value)
        if ($index -lt 0) { 99 } else { $index }
    }
    # The colour of one value in one column, for the objects that have it: a change takes the
    # tone of its kind of object, and when the objects counted are of different kinds with
    # different tones, the count is neutral.
    $toneOf = {
        param([string] $column, [string] $value, [object[]] $items)
        if ($column -ne 'Change') {
            if ($tone.ContainsKey($value)) { return $tone[$value] } else { return 'none' }
        }
        $found = @($items | ForEach-Object {
                $changeColour = $Types[[string]$_.Type].Changes
                if ($changeColour -and $changeColour.ContainsKey($value)) { $changeColour[$value] } else { 'none' }
            } | Sort-Object -Unique)
        if ($found.Count -eq 1) { $found[0] } else { 'none' }
    }
    $tag = {
        param([string] $column, [string] $value, [string] $label, [object[]] $items)
        $class = "tone-$(& $toneOf $column $value $items)"
        if ($column -eq 'Change') {
            $class = "chg chg-$($value.ToLowerInvariant()) $class"
        }
        "<span class=`"tag $class`">$(& $encode $label)</span>"
    }
    $firstTagColumn = {
        param($part)
        $tagColumns | Where-Object { $_ -in $Types[$part.Type].Columns } | Select-Object -First 1
    }
    # The values of a column counted, in the order of $changeOrder and $valueOrder.
    $countOf = {
        param([string] $column, [object[]] $items)
        $items | Group-Object -Property $column | Where-Object Name |
            Sort-Object -Property @{ Expression = { & $rank ($changeOrder + $valueOrder) $_.Name } }, Name
    }

    $created = Format-ReportCell -Value $CreatedAt
    $allItems = @($Section | ForEach-Object { $_.Items })
    $isChangeReport = $allItems.Count -gt 0 -and @($Section | Where-Object Type -NE 'WinOpsAudit.ReportChange').Count -eq 0

    $html = [System.Text.StringBuilder]::new()
    $line = { param($text) [void]$html.Append($text).Append("`n") }

    & $line '<!DOCTYPE html>'
    & $line '<html lang="en">'
    & $line '<head>'
    & $line '<meta charset="utf-8">'
    & $line "<meta http-equiv=`"Content-Security-Policy`" content=`"default-src 'none'; style-src 'sha256-$hash'; base-uri 'none'; form-action 'none'`">"
    & $line '<meta name="referrer" content="no-referrer">'
    & $line '<meta name="viewport" content="width=device-width, initial-scale=1">'
    & $line '<meta name="color-scheme" content="light dark">'
    & $line "<meta name=`"generator`" content=`"WinOpsAudit $(& $encode $ModuleVersion)`">"
    & $line "<title>$(& $encode $Title)</title>"
    & $line "<style>$css</style>"
    & $line '</head>'
    & $line '<body>'
    & $line '<header>'
    & $line "<h1>$(& $encode $Title)</h1>"
    & $line "<p class=`"meta`">Made on $created UTC by WinOpsAudit $(& $encode $ModuleVersion). All times are in UTC.</p>"
    if ($isChangeReport) {
        # To the second: two runs made in the same minute must not read as the same run.
        $stamp = {
            param($Value)
            if ($Value -is [datetime]) {
                "$($Value.ToUniversalTime().ToString('yyyy-MM-dd HH:mm:ss', [cultureinfo]::InvariantCulture)) UTC"
            } elseif ($Value) {
                "$(Format-ReportCell -Value $Value) UTC"
            } else {
                'an unknown time'
            }
        }
        $first = $allItems[0]
        $before = & $stamp $first.ReferenceCreatedAt
        $after = & $stamp $first.DifferenceCreatedAt
        & $line "<p class=`"meta`">Compares the run of $before (before) with the run of $after (after).</p>"
    }

    $counted = $null
    if ($allItems.Count -gt 0) {
        # The totals: one block per value counted, across every section but the rule catalog,
        # whose severities describe rules, not problems found.
        $counted = foreach ($part in $Section) {
            $column = if ($part.Type -ne 'WinOpsAudit.Rule') { & $firstTagColumn $part }
            if ($column) {
                foreach ($item in $part.Items) {
                    [pscustomobject]@{ Column = $column; Value = [string]$item.$column; Item = $item }
                }
            }
        }
        if ($counted) {
            & $line '<div class="totals">'
            foreach ($group in & $countOf 'Value' @($counted)) {
                $column = @($group.Group)[0].Column
                $toneClass = & $toneOf $column $group.Name @($group.Group | ForEach-Object Item)
                $changeClass = if ($column -eq 'Change') { " chg-$($group.Name.ToLowerInvariant())" }
                & $line "<div class=`"total$changeClass tone-$toneClass`"><b>$($group.Count)</b><span>$(& $encode $group.Name)</span></div>"
            }
            & $line '</div>'
        }
    }
    & $line '</header>'
    & $line '<main>'

    if ($allItems.Count -eq 0) {
        & $line '<p class="empty">Nothing to report: no objects were given. For a comparison of two runs, this means nothing changed.</p>'
    } else {
        # The summary: a row per section, with its count and its values counted. With one section
        # and the totals above, it would only say the same again.
        if ($Section.Count -gt 1 -or -not $counted) {
            & $line '<section aria-labelledby="summary">'
            & $line '<h2 id="summary">Summary</h2>'
            & $line '<div class="scroll"><table>'
            & $line '<thead><tr><th scope="col">Section</th><th scope="col" class="num">Count</th><th scope="col">Breakdown</th></tr></thead>'
            & $line '<tbody>'
            $number = 0
            foreach ($part in $Section) {
                $number++
                $column = & $firstTagColumn $part
                $breakdown = if ($column) {
                    foreach ($group in & $countOf $column @($part.Items)) {
                        & $tag $column $group.Name "$($group.Name) $($group.Count)" @($group.Group)
                    }
                }
                & $line "<tr><td><a href=`"#section-$number`">$(& $encode $part.Title)</a></td><td class=`"num`">$(@($part.Items).Count)</td><td>$($breakdown -join '')</td></tr>"
            }
            & $line '</tbody></table></div>'
            & $line '</section>'
        }

        $number = 0
        foreach ($part in $Section) {
            $number++
            $columns = $Types[$part.Type].Columns
            $nameProperty = $Types[$part.Type].Name
            & $line "<section aria-labelledby=`"section-$number`">"
            & $line "<h2 id=`"section-$number`">$(& $encode $part.Title) ($(@($part.Items).Count))</h2>"
            if ($part.Type -eq 'WinOpsAudit.ReportChange') {
                & $line '<p class="meta">Added: in the after run, not in the before run. Removed: in the before run, not in the after run. Changed: in both, with different values.</p>'
            }
            & $line '<div class="scroll"><table>'
            $head = foreach ($name in $columns) {
                $isNumber = $part.Items | Where-Object { $null -ne $_.$name } | Select-Object -First 1 |
                    ForEach-Object { $_.$name -is [System.ValueType] -and $_.$name -isnot [bool] -and $_.$name -isnot [datetime] }
                $class = if ($isNumber) { ' class="num"' } else { '' }
                $label = if ($Labels.ContainsKey($name)) { $Labels[$name] } else { $name }
                "<th scope=`"col`"$class>$(& $encode $label)</th>"
            }
            & $line "<thead><tr>$($head -join '')</tr></thead>"
            & $line '<tbody>'
            $rows = $part.Items | Sort-Object -Stable -Property @(
                @{ Expression = { & $rank $changeOrder $_.Change } }
                @{ Expression = { & $rank $valueOrder $_.Severity } }
                @{ Expression = { & $rank $valueOrder $_.Status } }
                @{ Expression = { [string]$_.Rule } }
                @{ Expression = { [string]$_.$nameProperty } })
            foreach ($item in $rows) {
                $cells = foreach ($name in $columns) {
                    $value = $item.$name
                    $text = Format-ReportCell -Value $value
                    if ($name -in $tagColumns -and $text) {
                        "<td>$(& $tag $name $text $text @($item))</td>"
                    } elseif ($name -eq 'Rule' -and $RuleTitles.ContainsKey($text)) {
                        "<td><abbr title=`"$(& $encode $RuleTitles[$text])`">$(& $encode $text)</abbr></td>"
                    } elseif ($value -is [System.ValueType] -and $value -isnot [bool] -and $value -isnot [datetime]) {
                        "<td class=`"num`">$(& $encode $text)</td>"
                    } elseif ($text.Length -gt 60) {
                        "<td class=`"wrap`">$(& $encode $text)</td>"
                    } elseif ($text.Length -le 32) {
                        "<td class=`"nw`">$(& $encode $text)</td>"
                    } else {
                        "<td>$(& $encode $text)</td>"
                    }
                }
                & $line "<tr>$($cells -join '')</tr>"
            }
            & $line '</tbody></table></div>'
            & $line '</section>'
        }
    }

    & $line '</main>'
    & $line '<footer><p>WinOpsAudit only reads: making this report changed nothing on the systems it audited. <a href="https://github.com/zxxdev/winops-audit">github.com/zxxdev/winops-audit</a></p></footer>'
    & $line '</body>'
    & $line '</html>'
    $html.ToString()
}
