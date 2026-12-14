function Get-WinOpsAuditComputer {
    # The help is written in docs/commands/WinOpsAudit/Get-WinOpsAuditComputer.md and built into
    # this file by ./build.ps1 -Task Help.
    # .ExternalHelp WinOpsAudit-help.xml
    [CmdletBinding(DefaultParameterSetName = 'Credential', HelpUri = 'https://github.com/zxxdev/winops-audit/blob/main/docs/commands/WinOpsAudit/Get-WinOpsAuditComputer.md')]
    [OutputType('WinOpsAudit.ComputerAudit')]
    param(
        [Parameter(Mandatory, Position = 0, ValueFromPipeline, ValueFromPipelineByPropertyName)]
        # In this order: PowerShell takes the first alias the object has as a property, and the
        # objects of Get-ADComputer have a Name too, the short one.
        [Alias('DNSHostName', 'Name', 'CN')]
        [ValidateNotNullOrEmpty()]
        [string[]] $ComputerName,

        [Parameter(ParameterSetName = 'Credential')]
        [pscredential] $Credential,

        [Parameter(Mandatory, ParameterSetName = 'Secret')]
        [ValidateNotNullOrEmpty()]
        [string] $SecretName,

        [Parameter(ParameterSetName = 'Secret')]
        [ValidateNotNullOrEmpty()]
        [string] $Vault,

        [ValidateRange(1, 64)]
        [int] $ThrottleLimit = 8,

        [ValidateRange(1, 3600)]
        [int] $TimeoutSeconds = 60
    )

    begin {
        Assert-WindowsHost -Cmdlet $PSCmdlet
        # The credential is read once, before any computer is reached: a secret that cannot be
        # read stops everything, instead of failing on every computer.
        if ($PSCmdlet.ParameterSetName -eq 'Secret') {
            $Credential = Get-SecretCredential -Name $SecretName -Vault $Vault -Cmdlet $PSCmdlet
        }
        $names = [System.Collections.Generic.List[string]]::new()
        $seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    }

    process {
        # Each computer once, however many times it comes, in the order it first came.
        foreach ($name in $ComputerName) {
            $name = "$name".Trim()
            if ($name -and $seen.Add($name)) {
                $names.Add($name)
            }
        }
    }

    end {
        if (-not $names.Count) {
            return
        }
        $how = if ($Credential) { "as $($Credential.UserName)" } else { 'as the current user' }
        Write-Verbose "Auditing $($names.Count) computer(s) $how, $ThrottleLimit at a time, $TimeoutSeconds s each at most."

        # Runs in a runspace of the engine, once per computer, with the module's private helpers.
        $work = {
            param([string] $Target, [pscredential] $Credential, [int] $TimeoutSeconds)
            Get-RemoteInventory -ComputerName $Target -Credential $Credential -TimeoutSeconds $TimeoutSeconds
        }
        $engine = @{
            Target         = $names.ToArray()
            ScriptBlock    = $work
            Parameters     = @{ Credential = $Credential; TimeoutSeconds = $TimeoutSeconds }
            ThrottleLimit  = $ThrottleLimit
            TimeoutSeconds = $TimeoutSeconds
        }
        Get-ParallelResult @engine | ForEach-Object {
            $result = $_
            [pscustomobject]@{
                PSTypeName   = 'WinOpsAudit.ComputerAudit'
                ComputerName = $result.Target
                Status       = $result.Status
                Reason       = $result.Reason
                CheckedAt    = $result.StartedAt
                Duration     = $result.Duration
                Inventory    = @($result.Output | Where-Object { $_.PSObject.TypeNames -contains 'WinOpsAudit.Inventory' })[0]
            }
        }
    }
}
