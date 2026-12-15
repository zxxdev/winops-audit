# 0007. Format only in the report layer, and compare runs by key

- **Status:** accepted
- **Date:** 2026-12-14

## Context

Every audit cmdlet returns objects, so their results can be filtered, sorted and passed to other
scripts. Administrators also need something to hand over or keep: a page to read, a spreadsheet,
and a file to compare with the next run, to see what was fixed and what is new.

PowerShell's own `ConvertTo-Html` and `Export-Csv` fall short on these objects: nested evidence
becomes `System.Object[]` or `@{...}` text, dates lose their time zone, `ConvertTo-Html` leaves
the data unencoded, and `Compare-Object` compares whole objects, so a certificate whose
`DaysLeft` went down by one day counts as removed and added again.

The module is also read-only by design ([ADR 0001](0001-read-only-module.md)): writing a report is
the first time it writes anything.

## Options

1. **Format inside each audit cmdlet** (`-AsHtml`, `-OutFile`). One step for the user, but every
   cmdlet would grow the same parameters and the same code, and an object that has already been
   turned into text cannot be filtered any more.
2. **Leave formatting to PowerShell's own cmdlets.** Nothing to write, but the problems above
   remain, and there is no way to compare two runs.
3. **A report layer of two cmdlets.** `Export-WinOpsAuditReport` takes the objects of any audit
   and writes HTML, CSV or JSON; `Compare-WinOpsAuditReport` reads two JSON reports. Each kind of
   object has an entry in `Data/Reports.psd1`: its key, the properties that are not changes, its
   name and its HTML columns.

## Decision

Option 3. The audit cmdlets keep returning objects and nothing else; the report layer is the only
place where they become text, and the only code that writes a file.

- **JSON is the format to keep and compare.** It holds every property, nested evidence included,
  with dates in UTC so runs in different time zones agree. It says what it is and its version
  (`"format": "WinOpsAudit.Report", "version": 1`), so a newer file is refused with a clear message
  instead of being misread. It is read with `System.Text.Json`, not `ConvertFrom-Json`, which turns
  text that looks like a date into a local date.
- **Objects are matched by key, not compared whole.** A certificate by computer, store and
  thumbprint; a folder finding by path, rule, SID and what it applies to; an AD-003 finding also by
  the SID of the group, because one account can be in two privileged groups. What changes by
  itself (days left or unused, the time of the check, the server asked, the Detail text written
  from the other properties) is not a change. Two objects with the same key are matched in order.
- **The report is written in one place.** `Export-WinOpsAuditReport` writes it with
  `File.WriteAllText` to a file of its own beside the report and puts it in place with `File.Move`
  (`File.Delete` clears it away if the move fails), so a failure halfway never leaves a report cut
  short. The test that keeps the module read-only allows exactly those three calls and no other,
  and an existing file is replaced only with `-Force`. The format, the folder and whether
  the file exists are checked before the audit sends its first object; a mix of kinds of object,
  which a CSV cannot hold, can only be seen once the last one has arrived.
- **The HTML runs nothing.** No script, a Content-Security-Policy that allows only its own style
  block by hash, and every value encoded: an account name can be made to look like HTML.
- **CSV cells cannot become formulas.** A value that starts with `=`, `+`, `-` or `@` and is not a
  number gets a leading apostrophe, because the text comes from the audited systems.

## Consequences

- Any audit, current or future, gets the three formats and the comparison by adding one entry to
  `Data/Reports.psd1`; a test fails if a cmdlet returns a type with no entry.
- A choice of key is a choice of what counts as "the same object". A folder entry whose rights
  change is "changed"; one whose SID changes is "removed" and "added". If a key turns out to be
  wrong, old reports still load, but the comparison may say "removed and added" where "changed"
  was meant.
- Reports compare well only when made by the same commands: a kind of object in one report only
  writes a warning and counts everything as added or removed. The report does not record which
  commands made it, or with which parameters.
- The CSV starts with a byte order mark for Excel, which some Unix tools show as a stray
  character at the start of the first header.
- Not done: reading the CSV or HTML back, sending reports anywhere, or scheduling runs. Those are
  for the caller's own scripts and tools.
