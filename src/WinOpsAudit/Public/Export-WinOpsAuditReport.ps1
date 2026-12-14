function Export-WinOpsAuditReport {
    # The help is written in docs/commands/WinOpsAudit/Export-WinOpsAuditReport.md and built into
    # this file by ./build.ps1 -Task Help.
    # .ExternalHelp WinOpsAudit-help.xml
    [CmdletBinding(SupportsShouldProcess, HelpUri = 'https://github.com/zxxdev/winops-audit/blob/main/docs/commands/WinOpsAudit/Export-WinOpsAuditReport.md')]
    [OutputType([System.IO.FileInfo])]
    param(
        [Parameter(Mandatory, Position = 0)]
        [ValidateNotNullOrEmpty()]
        [string] $Path,

        [Parameter(Mandatory, ValueFromPipeline)]
        [AllowNull()]
        [psobject] $InputObject,

        [ValidateSet('Html', 'Csv', 'Json')]
        [string] $Format,

        [ValidateNotNullOrEmpty()]
        [string] $Title = 'WinOpsAudit report',

        [switch] $Force,

        [switch] $PassThru
    )

    begin {
        # The format, the folder and whether the file exists are checked before the audit sends
        # its first object, so a long audit does not run for nothing. A mix of kinds in a CSV can
        # only be seen at the end.
        $types = Get-ReportData
        $file = $PSCmdlet.GetUnresolvedProviderPathFromPSPath($Path)
        if (-not $Format) {
            $Format = switch ([System.IO.Path]::GetExtension($file).ToLowerInvariant()) {
                '.html' { 'Html' }
                '.htm' { 'Html' }
                '.csv' { 'Csv' }
                '.json' { 'Json' }
                default {
                    $message = "Cannot tell the format from the file name '$Path': give -Format Html, Csv or Json, or end the name in .html, .csv or .json."
                    $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new(
                            [System.ArgumentException]::new($message), 'UnknownFormat',
                            [System.Management.Automation.ErrorCategory]::InvalidArgument, $Path))
                }
            }
        }
        $folder = [System.IO.Path]::GetDirectoryName($file)
        if ($folder -and -not [System.IO.Directory]::Exists($folder)) {
            $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new(
                    [System.IO.DirectoryNotFoundException]::new("The folder '$folder' does not exist."), 'FolderNotFound',
                    [System.Management.Automation.ErrorCategory]::ObjectNotFound, $folder))
        }
        if ([System.IO.Directory]::Exists($file)) {
            $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new(
                    [System.IO.IOException]::new("'$file' is a folder: give the path of the report file."), 'PathIsFolder',
                    [System.Management.Automation.ErrorCategory]::InvalidArgument, $file))
        }
        # The module never changes what is there: an existing file is replaced only when asked.
        if ([System.IO.File]::Exists($file) -and -not $Force) {
            $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new(
                    [System.IO.IOException]::new("The file '$file' already exists. Use -Force to replace it."), 'FileExists',
                    [System.Management.Automation.ErrorCategory]::ResourceExists, $file))
        }
        $objects = [System.Collections.Generic.List[object]]::new()
    }

    process {
        # -InputObject may also be given a list, not only one object from the pipeline.
        foreach ($object in $InputObject) {
            if ($null -eq $object) {
                continue
            }
            if (-not (Get-ReportObjectType -InputObject $object -Types $types)) {
                $kind = @($object.PSObject.TypeNames)[0]
                $message = "A $kind is not a WinOpsAudit result: give this cmdlet the output of a Get-WinOpsAudit* cmdlet or of Compare-WinOpsAuditReport. The other objects are still written."
                Write-Error -Message $message -Category InvalidType -ErrorId 'NotAnAuditObject' -TargetObject $object
                continue
            }
            $objects.Add($object)
        }
    }

    end {
        $sections = @(Group-ReportObject -InputObject $objects.ToArray() -Types $types)
        $module = $ExecutionContext.SessionState.Module.Version.ToString()
        $now = Get-CurrentTime

        switch ($Format) {
            'Json' {
                $text = ConvertTo-ReportJson -Section $sections -Title $Title -CreatedAt $now -ModuleVersion $module
                $encoding = [System.Text.UTF8Encoding]::new($false)
            }
            'Html' {
                $ruleTitles = @{}
                foreach ($rule in Get-RuleData) { $ruleTitles[$rule.Id] = $rule.Title }
                $htmlArguments = @{
                    Section       = $sections
                    Types         = $types
                    Labels        = Get-ReportData -Labels
                    RuleTitles    = $ruleTitles
                    Title         = $Title
                    CreatedAt     = $now
                    ModuleVersion = $module
                }
                $text = ConvertTo-ReportHtml @htmlArguments
                $encoding = [System.Text.UTF8Encoding]::new($false)
            }
            'Csv' {
                if ($sections.Count -gt 1) {
                    $kinds = ($sections | ForEach-Object Type) -join ', '
                    $message = "A CSV file holds one kind of object, and these are $($sections.Count): $kinds. Export each kind to its own CSV file, or use HTML or JSON."
                    $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new(
                            [System.InvalidOperationException]::new($message), 'MixedKinds',
                            [System.Management.Automation.ErrorCategory]::InvalidData, $kinds))
                }
                if ($sections.Count -eq 1) {
                    $text = ConvertTo-ReportCsv -Section $sections[0]
                } else {
                    # A CSV file takes its columns from the objects: with none, there is not even
                    # a header row, and an empty file looks the same as one that failed.
                    $text = ''
                    Write-Warning -Message "There are no objects to write, so the CSV file '$file' is empty, without even a header row. An HTML or JSON report says that nothing was found."
                }
                # With a byte order mark: without it, Excel reads UTF-8 text as the old code page.
                $encoding = [System.Text.UTF8Encoding]::new($true)
            }
        }

        if (-not $PSCmdlet.ShouldProcess($file, "Write a $Format report of $($objects.Count) object(s)")) {
            return
        }
        # The one place where the module writes a file: the report it was asked for, nowhere else.
        # It is written first to a file of its own beside the report, then moved over it in one
        # step, so a failure halfway leaves the old report whole, never a report cut short. The
        # move replaces a file only with -Force, so a file made meanwhile is not overwritten.
        $name = [System.IO.Path]::GetFileName($file)
        $temporary = [System.IO.Path]::Combine($folder, ".$name.$([guid]::NewGuid().ToString('N')).tmp")
        try {
            [System.IO.File]::WriteAllText($temporary, $text, $encoding)
            [System.IO.File]::Move($temporary, $file, $Force.IsPresent)
        } catch {
            $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new(
                    $_.Exception, 'ReportNotWritten', [System.Management.Automation.ErrorCategory]::WriteError, $file))
        } finally {
            if ([System.IO.File]::Exists($temporary)) {
                [System.IO.File]::Delete($temporary)
            }
        }
        if ($PassThru) {
            [System.IO.FileInfo]::new($file)
        }
    }
}
