function Get-WinOpsAuditFolderPermission {
    # The help is written in docs/commands/WinOpsAudit/Get-WinOpsAuditFolderPermission.md and
    # built into this file by ./build.ps1 -Task Help.
    # .ExternalHelp WinOpsAudit-help.xml
    [CmdletBinding(HelpUri = 'https://github.com/zxxdev/winops-audit/blob/main/docs/commands/WinOpsAudit/Get-WinOpsAuditFolderPermission.md')]
    [OutputType('WinOpsAudit.FolderPermissionFinding')]
    param(
        [Parameter(Mandatory, Position = 0, ValueFromPipeline, ValueFromPipelineByPropertyName)]
        [Alias('FullName')]
        [string[]] $Path,

        [ValidateRange(0, 1000)]
        [int] $Depth,

        [ValidateNotNullOrEmpty()]
        [string[]] $AllowedFullControl
    )

    begin {
        Assert-WindowsHost -Cmdlet $PSCmdlet

        # Who may have full control without a finding, by SID: BUILTIN\Administrators, SYSTEM,
        # CREATOR OWNER and NT SERVICE\TrustedInstaller, plus what the caller adds. Domain Admins
        # of any domain are allowed too (see Get-FolderPermissionFinding).
        $allowed = [System.Collections.Generic.List[string]]::new()
        $allowed.AddRange([string[]]@(
                'S-1-5-32-544'
                'S-1-5-18'
                'S-1-3-0'
                'S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464'
            ))
        foreach ($identity in $AllowedFullControl) {
            try {
                $allowed.Add((ConvertTo-Sid -Identity $identity -ErrorAction Stop))
            } catch {
                # A name that does not exist is a mistake in the command: stop before reading.
                $exception = [System.ArgumentException]::new(
                    "AllowedFullControl: Windows does not know the account '$identity': $($_.Exception.GetBaseException().Message)")
                $record = [System.Management.Automation.ErrorRecord]::new(
                    $exception, 'UnknownAccount', [System.Management.Automation.ErrorCategory]::InvalidArgument, $identity)
                $PSCmdlet.ThrowTerminatingError($record)
            }
        }

        $severity = @{}
        foreach ($rule in Get-RuleData) {
            $severity[$rule.Id] = $rule.Severity
        }

        # Each SID is looked up once per run, however many folders it appears on.
        $accounts = @{}
        $resolveAccount = {
            param([string] $Sid)
            if (-not $accounts.ContainsKey($Sid)) {
                $accounts[$Sid] = try {
                    Resolve-AccountSid -Sid $Sid -ErrorAction Stop
                } catch {
                    Write-Verbose "Could not look up ${Sid}: $($_.Exception.GetBaseException().Message)"
                    [pscustomobject]@{ Name = $null; AccountType = 'Unknown' }
                }
            }
            $accounts[$Sid]
        }

        $computerName = [Environment]::MachineName
        $limitDepth = $PSBoundParameters.ContainsKey('Depth')
    }

    process {
        foreach ($item in $Path) {
            $resolved = Resolve-Path -LiteralPath $item -ErrorAction Ignore
            if (-not $resolved -or $resolved.Provider.Name -ne 'FileSystem' -or
                -not (Test-Path -LiteralPath $resolved.ProviderPath -PathType Container)) {
                Write-Error -Message "Cannot audit '$item': it is not a folder that exists." -Category ObjectNotFound -TargetObject $item
                continue
            }
            $root = $resolved.ProviderPath

            # Depth first, and in name order: a stack of the folders still to read. The findings
            # go down the pipeline as they are found; nothing is kept but the folders to visit.
            $pending = [System.Collections.Generic.Stack[object]]::new()
            $pending.Push([pscustomobject]@{ Path = $root; Level = 0 })
            while ($pending.Count -gt 0) {
                $current = $pending.Pop()

                $security = $null
                try {
                    $security = Get-FolderSecurity -Path $current.Path -ErrorAction Stop
                } catch {
                    # A folder that cannot be read does not stop the audit: it says which, and
                    # "could not check" never looks like "no findings".
                    $reason = $_.Exception.GetBaseException()
                    $category = if ($reason -is [System.UnauthorizedAccessException]) { 'PermissionDenied' } else { 'ReadError' }
                    Write-Error -Message "Could not read the permissions of $($current.Path): $($reason.Message)" -Category $category -TargetObject $current.Path
                }

                if ($security) {
                    $findingArguments = @{
                        Folder             = $security
                        IsRoot             = $current.Level -eq 0
                        AllowedFullControl = $allowed
                        ResolveAccount     = $resolveAccount
                    }
                    foreach ($finding in Get-FolderPermissionFinding @findingArguments) {
                        [pscustomobject]@{
                            PSTypeName   = 'WinOpsAudit.FolderPermissionFinding'
                            ComputerName = $computerName
                            Path         = $current.Path
                            Rule         = $finding.Rule
                            Severity     = $severity[$finding.Rule]
                            Identity     = $finding.Identity
                            Sid          = $finding.Sid
                            AccountType  = $finding.AccountType
                            Rights       = $finding.Rights
                            IsInherited  = $finding.IsInherited
                            AppliesTo    = $finding.AppliesTo
                            Detail       = $finding.Detail
                        }
                    }
                }

                if ($limitDepth -and $current.Level -ge $Depth) {
                    continue
                }
                try {
                    $children = @(Get-SubFolder -Path $current.Path -ErrorAction Stop)
                } catch {
                    $reason = $_.Exception.GetBaseException()
                    $category = if ($reason -is [System.UnauthorizedAccessException]) { 'PermissionDenied' } else { 'ReadError' }
                    Write-Error -Message "Could not list the folders inside $($current.Path): $($reason.Message)" -Category $category -TargetObject $current.Path
                    continue
                }
                # Pushed last name first, so they come out in name order.
                foreach ($child in $children | Sort-Object -Property Name -Descending) {
                    # From the name, not FullName: on Windows the folder was listed by its
                    # extended path (\\?\), which is not what the findings should show.
                    $childPath = [System.IO.Path]::Join($current.Path, $child.Name)
                    if ($child.Attributes -band [System.IO.FileAttributes]::ReparsePoint) {
                        # A junction, a symbolic link or another reparse point (a DFS link, a
                        # OneDrive folder) can lead out of the tree, or into a loop. Not audited,
                        # and said out loud: skipped must not look like "no findings".
                        Write-Warning "Skipped $childPath and everything inside it: it is a junction, a symbolic link or another reparse point."
                        continue
                    }
                    $pending.Push([pscustomobject]@{ Path = $childPath; Level = $current.Level + 1 })
                }
            }
        }
    }
}
