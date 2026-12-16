# Many computers at once: the parallel engine (Get-ParallelResult), how a failure is read
# (ConvertTo-TargetFailure), the credential from SecretManagement and Get-WinOpsAuditComputer.
#
# The engine runs real runspaces with made-up work, so it is tested the same on Linux and on
# Windows and no computer is reached. Pester's mocks do not reach those runspaces (each one loads
# the module anew), so the work here is plain script blocks. They wait on events the test sets,
# never on the clock: only the timeout tests take a second, the shortest timeout there is.
#
# The last block reaches a real computer over WinRM: the Windows runner of CI, prepared by
# ./build.ps1 -Task RemoteUp, which turns WinRM on and makes a local account with a random
# password, kept in a SecretManagement vault. Those tests are tagged Remote and only run with
# ./build.ps1 -Remote; without the preparation they fail with the command that makes it.

# Variables set in BeforeDiscovery and BeforeAll are read in the It blocks, which the analyzer
# does not follow.
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: set in BeforeAll, read in It.')]
# The computer names are made up (srv-a, and .invalid, which never resolves) or come from
# RemoteUp: none is a real computer of anyone's.
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingComputerNameHardcoded', '',
    Justification = 'Made-up names: the engine is replaced, or the name cannot resolve.')]
param()

BeforeAll {
    $manifest = Join-Path $PSScriptRoot '../src/WinOpsAudit/WinOpsAudit.psd1'
    Import-Module $manifest -Force

    # A credential with a password nobody knows, made for one test. It never exists as plain
    # text outside this function.
    function Get-RandomCredential {
        param([string] $UserName = 'audit.reader')
        $bytes = [byte[]]::new(24)
        [System.Security.Cryptography.RandomNumberGenerator]::Fill($bytes)
        $password = [securestring]::new()
        foreach ($character in [System.Convert]::ToBase64String($bytes).ToCharArray()) {
            $password.AppendChar($character)
        }
        $password.MakeReadOnly()
        [pscredential]::new($UserName, $password)
    }

    # Stands in for Get-Secret of SecretManagement: 'audit' holds a credential, 'pin' only a
    # password, and any other name does not exist.
    function Get-TestSecret {
        [CmdletBinding()]
        param([string] $Name, [string] $Vault)
        $script:secretAsked = @{ Name = $Name; Vault = $Vault }
        switch ($Name) {
            'audit' { $script:storedCredential }
            'pin' { $script:storedCredential.Password }
            default { throw "The secret $Name was not found." }
        }
    }
}

AfterAll {
    Remove-Module WinOpsAudit -ErrorAction Ignore
}

Describe 'The parallel engine' {
    It 'gives one result per target, named after it, with what the work returned (@remote.isolation)' {
        $results = @(InModuleScope WinOpsAudit {
                Get-ParallelResult -Target 'srv-a', 'srv-b', 'srv-c' -ScriptBlock { param($Target) "hello $Target" }
            })
        $results.Count | Should -Be 3
        @($results.Target | Sort-Object) | Should -Be 'srv-a', 'srv-b', 'srv-c'
        foreach ($result in $results) {
            $result.PSObject.TypeNames | Should -Contain 'WinOpsAudit.TargetResult'
            $result.Status | Should -Be 'Ok'
            $result.Reason | Should -BeNullOrEmpty
            $result.Output | Should -Be "hello $($result.Target)"
            $result.Duration | Should -BeOfType [timespan]
            $result.StartedAt.Kind | Should -Be 'Utc'
        }
    }

    It 'never works on more targets at once than the limit, and reaches it (@remote.throttle)' {
        $state = [hashtable]::Synchronized(@{ Running = 0; Most = 0 })
        $full = [System.Threading.ManualResetEventSlim]::new($false)
        $results = @(InModuleScope WinOpsAudit -Parameters @{ Shared = @{ State = $state; Full = $full } } {
                $targets = 1..10 | ForEach-Object { "srv-$_" }
                Get-ParallelResult -Target $targets -ThrottleLimit 3 -Parameters $Shared -ScriptBlock {
                    param($Target, $State, $Full)
                    [System.Threading.Monitor]::Enter($State)
                    try {
                        $State.Running++
                        if ($State.Running -gt $State.Most) {
                            $State.Most = $State.Running
                        }
                        if ($State.Running -ge 3) {
                            $Full.Set()
                        }
                    } finally {
                        [System.Threading.Monitor]::Exit($State)
                    }
                    # The first three wait for each other, so the limit is reached; the rest go on.
                    [void] $Full.Wait(10000)
                    [System.Threading.Monitor]::Enter($State)
                    try {
                        $State.Running--
                    } finally {
                        [System.Threading.Monitor]::Exit($State)
                    }
                    $Target
                }
            })
        $results.Count | Should -Be 10
        @($results.Status | Sort-Object -Unique) | Should -Be 'Ok'
        $state.Most | Should -Be 3
    }

    It 'cuts off a target that takes too long, goes on without waiting for it, and gives its place to the next (@remote.timeout)' {
        $gate = [System.Threading.ManualResetEventSlim]::new($false)
        try {
            # One at a time: if the stuck target kept its place, the other two would never start.
            $results = @(InModuleScope WinOpsAudit -Parameters @{ Gate = $gate } {
                    Get-ParallelResult -Target 'stuck', 'srv-a', 'srv-b' -ThrottleLimit 1 -TimeoutSeconds 1 -Parameters @{ Gate = $Gate } -ScriptBlock {
                        param($Target, $Gate)
                        # A wait inside .NET does not end when PowerShell asks it to stop.
                        if ($Target -eq 'stuck') {
                            $Gate.Wait()
                        }
                        "done $Target"
                    }
                })
        } finally {
            $gate.Set()
        }
        $results.Count | Should -Be 3
        $stuck = $results | Where-Object Target -EQ 'stuck'
        $stuck.Status | Should -Be 'TimedOut'
        $stuck.Reason | Should -Be 'No result after 1 s.'
        $stuck.Output | Should -BeNullOrEmpty
        $others = @($results | Where-Object Target -NE 'stuck')
        @($others.Status) | Should -Be 'Ok', 'Ok'
        @($others.Output) | Should -Be 'done srv-a', 'done srv-b'
    }

    It 'goes on when a target fails or does not answer, and says why for each (@remote.isolation)' {
        $results = @(InModuleScope WinOpsAudit {
                Get-ParallelResult -Target 'broken', 'srv-a', 'nobody', 'refused', 'srv-b' -ThrottleLimit 2 -ScriptBlock {
                    param($Target)
                    switch ($Target) {
                        'broken' { throw 'The disk is on fire.' }
                        'nobody' { throw [System.Net.Sockets.SocketException]::new(11001) }
                        'refused' { throw [System.UnauthorizedAccessException]::new('Access is denied.') }
                        default { "fine $Target" }
                    }
                }
            })
        $statusOf = @{}
        $results | ForEach-Object { $statusOf[$_.Target] = $_ }
        $statusOf.Count | Should -Be 5
        $statusOf['broken'].Status | Should -Be 'Error'
        $statusOf['broken'].Reason | Should -Be 'The disk is on fire.'
        $statusOf['nobody'].Status | Should -Be 'NoResponse'
        $statusOf['nobody'].Reason | Should -Not -BeNullOrEmpty
        $statusOf['refused'].Status | Should -Be 'AccessDenied'
        $statusOf['refused'].Reason | Should -Be 'Access is denied.'
        $statusOf['srv-a'].Status | Should -Be 'Ok'
        $statusOf['srv-b'].Output | Should -Be 'fine srv-b'
    }

    It 'says what a target wrote as an error without failing, and keeps its result (@remote.isolation)' {
        $result = InModuleScope WinOpsAudit {
            Get-ParallelResult -Target 'srv-a' -ScriptBlock {
                param($Target)
                Write-Error 'Could not read the installed updates.'
                "inventory of $Target"
            }
        }
        $result.Status | Should -Be 'Ok'
        $result.Reason | Should -Be 'Could not read the installed updates.'
        $result.Output | Should -Be 'inventory of srv-a'
    }

    It 'gives each result as soon as its target ends, not when all have (@remote.isolation)' {
        $gate = [System.Threading.ManualResetEventSlim]::new($false)
        try {
            # The slow target waits until the caller has the fast one's result. If the engine
            # kept the results until the end, the slow one would be cut off by the timeout.
            $results = @(InModuleScope WinOpsAudit -Parameters @{ Gate = $gate } {
                    Get-ParallelResult -Target 'slow', 'fast' -ThrottleLimit 2 -TimeoutSeconds 10 -Parameters @{ Gate = $Gate } -ScriptBlock {
                        param($Target, $Gate)
                        if ($Target -eq 'slow' -and -not $Gate.Wait(30000)) {
                            throw 'Never released.'
                        }
                        $Target
                    } | ForEach-Object {
                        if ($_.Target -eq 'fast') {
                            $Gate.Set()
                        }
                        $_
                    }
                })
        } finally {
            $gate.Set()
        }
        @($results.Target) | Should -Be 'fast', 'slow'
        @($results.Status) | Should -Be 'Ok', 'Ok'
    }

    It 'runs the work inside the module, where the private helpers are (@remote.isolation)' {
        $result = InModuleScope WinOpsAudit {
            Get-ParallelResult -Target 'Sales (EMEA)' -ScriptBlock {
                param($Target)
                ConvertTo-LdapFilterValue -Text $Target
            }
        }
        $result.Status | Should -Be 'Ok' -Because $result.Reason
        $result.Output | Should -Be 'Sales \28EMEA\29'
    }

    It 'stops the work still running when the caller stops reading (@remote.isolation)' {
        $gate = [System.Threading.ManualResetEventSlim]::new($false)
        $ended = [System.Threading.CountdownEvent]::new(2)
        $marks = [System.Collections.Concurrent.ConcurrentQueue[string]]::new()
        try {
            $first = InModuleScope WinOpsAudit -Parameters @{ Shared = @{ Gate = $gate; Ended = $ended; Marks = $marks } } {
                Get-ParallelResult -Target 'quick', 'busy-1', 'busy-2' -ThrottleLimit 3 -Parameters $Shared -ScriptBlock {
                    param($Target, $Gate, $Ended, $Marks)
                    if ($Target -eq 'quick') {
                        return 'first'
                    }
                    try {
                        # Short waits, so PowerShell can stop the loop between them.
                        $released = $false
                        while (-not $released) {
                            $released = $Gate.Wait(50)
                        }
                        $Marks.Enqueue("$Target finished")
                    } finally {
                        [void] $Ended.Signal()
                    }
                } | Select-Object -First 1
            }
            $first.Target | Should -Be 'quick'
            $ended.Wait(10000) | Should -BeTrue -Because 'both busy targets must be stopped'
        } finally {
            $gate.Set()
        }
        $marks.Count | Should -Be 0 -Because 'a stopped target does not get to finish its work'
    }

    It 'hands the credential to the work whole, and never writes it, even with -Verbose (@remote.credential)' {
        $credential = Get-RandomCredential
        $output = @(InModuleScope WinOpsAudit -Parameters @{ Credential = $credential } {
                Get-ParallelResult -Target 'srv-a', 'srv-b' -Parameters @{ Credential = $Credential } -Verbose -ScriptBlock {
                    param([string] $Target, [pscredential] $Credential)
                    if ($Target -eq 'srv-b') {
                        throw "Could not log on to $Target as $($Credential.UserName)."
                    }
                    $Credential.GetType().Name, $Credential.UserName
                } 4>&1
            })
        $results = @($output | Where-Object { $_.PSObject.TypeNames -contains 'WinOpsAudit.TargetResult' })
        @(($results | Where-Object Target -EQ 'srv-a').Output) | Should -Be 'PSCredential', 'audit.reader'
        @($output | Where-Object { $_ -is [System.Management.Automation.VerboseRecord] }).Count | Should -BeGreaterThan 3
        $text = ($output | ForEach-Object { if ($_ -is [System.Management.Automation.VerboseRecord]) { $_.Message } else { $_ | Format-List * | Out-String } }) -join "`n"
        $text | Should -Match 'srv-b'
        $text | Should -Not -Match ([regex]::Escape($credential.GetNetworkCredential().Password))
    }
}

Describe 'How a failure is read (@remote.isolation)' {
    It 'reads <Case> as <Status>' -ForEach @(
        @{ Case = 'a wrong password over WinRM'; Status = 'AccessDenied'; Category = 'PermissionDenied'; Message = 'The user name or password is incorrect.'
            Id = 'HRESULT 0x8007052e,Microsoft.Management.Infrastructure.CimCmdlets.NewCimSessionCommand'
        }
        @{ Case = 'access denied, by its code alone'; Status = 'AccessDenied'; Category = 'NotSpecified'; Message = 'Access is denied.'
            Id = 'HRESULT 0x80070005,Microsoft.Management.Infrastructure.CimCmdlets.NewCimSessionCommand'
        }
        @{ Case = 'a computer WinRM cannot reach'; Status = 'NoResponse'; Category = 'NotSpecified'; Message = 'WinRM cannot complete the operation.'
            Id = 'HRESULT 0x80338126,Microsoft.Management.Infrastructure.CimCmdlets.NewCimSessionCommand'
        }
        @{ Case = 'a name that does not resolve'; Status = 'NoResponse'; Category = 'NotSpecified'; Message = 'The server name cannot be resolved.'
            Id = 'HRESULT 0x80072EE7,Microsoft.Management.Infrastructure.CimCmdlets.GetCimInstanceCommand'
        }
        @{ Case = 'a WinRM operation that ran out of time'; Status = 'TimedOut'; Category = 'NotSpecified'; Message = 'The operation timed out.'
            Id = 'HRESULT 0x80338029,Microsoft.Management.Infrastructure.CimCmdlets.GetCimInstanceCommand'
        }
        @{ Case = 'a refusal, by its category'; Status = 'AccessDenied'; Category = 'PermissionDenied'; Message = 'Not allowed.'; Id = 'Refused' }
        @{ Case = 'a connection error, by its category'; Status = 'NoResponse'; Category = 'ConnectionError'; Message = 'No connection.'; Id = 'NoConnection' }
        @{ Case = 'a timeout, by its category'; Status = 'TimedOut'; Category = 'OperationTimeout'; Message = 'Too slow.'; Id = 'TooSlow' }
        @{ Case = 'anything else'; Status = 'Error'; Category = 'InvalidData'; Message = 'The data makes no sense.'; Id = 'BadData' }
    ) {
        $record = [System.Management.Automation.ErrorRecord]::new([System.Exception]::new($Message), $Id, $Category, $null)
        $verdict = InModuleScope WinOpsAudit -Parameters @{ Record = $record } { ConvertTo-TargetFailure -ErrorRecord $Record }
        $verdict.Status | Should -Be $Status
        $verdict.Reason | Should -Be $Message
    }

    It 'looks inside the exceptions: a socket error inside a method call' {
        $inner = [System.Net.Sockets.SocketException]::new(10061)
        $outer = [System.Management.Automation.MethodInvocationException]::new('Exception calling "Connect": refused.', $inner)
        $record = [System.Management.Automation.ErrorRecord]::new($outer, 'MethodException', 'NotSpecified', $null)
        $verdict = InModuleScope WinOpsAudit -Parameters @{ Record = $record } { ConvertTo-TargetFailure -ErrorRecord $Record }
        $verdict.Status | Should -Be 'NoResponse'
        $verdict.Reason | Should -Be 'Exception calling "Connect": refused.'
    }

    It 'finds the code Windows put in an exception' {
        $exception = [System.Runtime.InteropServices.COMException]::new('Access is denied.', 0x80070005)
        $record = [System.Management.Automation.ErrorRecord]::new($exception, 'ComError', 'NotSpecified', $null)
        (InModuleScope WinOpsAudit -Parameters @{ Record = $record } { ConvertTo-TargetFailure -ErrorRecord $Record }).Status |
            Should -Be 'AccessDenied'
    }

    It 'reads a .NET timeout as TimedOut' {
        $record = [System.Management.Automation.ErrorRecord]::new([System.TimeoutException]::new('Too slow.'), 'Slow', 'NotSpecified', $null)
        (InModuleScope WinOpsAudit -Parameters @{ Record = $record } { ConvertTo-TargetFailure -ErrorRecord $Record }).Status |
            Should -Be 'TimedOut'
    }

    It 'gives the reason on one line' {
        $record = [System.Management.Automation.ErrorRecord]::new([System.Exception]::new("First line.`r`n   Second line.  "), 'Two', 'NotSpecified', $null)
        (InModuleScope WinOpsAudit -Parameters @{ Record = $record } { ConvertTo-TargetFailure -ErrorRecord $Record }).Reason |
            Should -Be 'First line. Second line.'
    }
}

Describe 'Get-WinOpsAuditComputer (@cmdlet.computer)' {
    BeforeEach {
        Mock -ModuleName WinOpsAudit Test-WindowsHost { $true }
        # The engine is replaced: these tests are about what the cmdlet asks of it and makes of
        # its results. The engine itself is tested above.
        Mock -ModuleName WinOpsAudit Get-ParallelResult {
            $script:engineAsked = $PesterBoundParameters
            foreach ($name in $Target) {
                $inventory = [pscustomobject]@{ PSTypeName = 'WinOpsAudit.Inventory'; ComputerName = $name.ToUpperInvariant(); OperatingSystem = 'Microsoft Windows Server 2025 Standard' }
                $status = if ($name -like 'down*') { 'NoResponse' } else { 'Ok' }
                [pscustomobject]@{
                    PSTypeName = 'WinOpsAudit.TargetResult'
                    Target     = $name
                    Status     = $status
                    Reason     = if ($status -ne 'Ok') { 'WinRM cannot complete the operation.' }
                    StartedAt  = [datetime]::new(2026, 12, 14, 9, 30, 0, [System.DateTimeKind]::Utc)
                    Duration   = [timespan]::FromSeconds(1.5)
                    Output     = @(if ($status -eq 'Ok') { $inventory })
                }
            }
        }
    }

    It 'gives one object per computer, with its status and its inventory' {
        $audit = @(Get-WinOpsAuditComputer -ComputerName 'srv-a', 'down-1')
        $audit.Count | Should -Be 2
        $audit[0].PSObject.TypeNames | Should -Contain 'WinOpsAudit.ComputerAudit'
        $audit[0].PSObject.Properties.Name | Should -Be 'ComputerName', 'Status', 'Reason', 'CheckedAt', 'Duration', 'Inventory'
        $audit[0].ComputerName | Should -Be 'srv-a'
        $audit[0].Status | Should -Be 'Ok'
        $audit[0].Inventory.ComputerName | Should -Be 'SRV-A'
        $audit[0].Duration | Should -Be ([timespan]::FromSeconds(1.5))
        $audit[1].Status | Should -Be 'NoResponse'
        $audit[1].Reason | Should -Be 'WinRM cannot complete the operation.'
        $audit[1].Inventory | Should -BeNullOrEmpty
    }

    It 'takes each computer once, from the pipeline too, and by property name' {
        $computers = [pscustomobject]@{ Name = 'srv-a' }, [pscustomobject]@{ DNSHostName = 'SRV-A' }, [pscustomobject]@{ CN = ' srv-b ' }
        $audit = @($computers | Get-WinOpsAuditComputer)
        @($audit.ComputerName) | Should -Be 'srv-a', 'srv-b'
        Should -Invoke -ModuleName WinOpsAudit Get-ParallelResult -Times 1 -Exactly
    }

    It 'takes the full DNS name of an Active Directory computer, not its short name' {
        # What Get-ADComputer returns: both names. Kerberos needs the full one.
        $computer = [pscustomobject]@{ Name = 'SRV-C'; DNSHostName = 'srv-c.contoso.test'; DistinguishedName = 'CN=SRV-C,OU=Servers,DC=contoso,DC=test' }
        $audit = @($computer | Get-WinOpsAuditComputer)
        $audit.ComputerName | Should -Be 'srv-c.contoso.test'
    }

    It 'passes the limit and the timeout to the engine, 8 and 60 s unless told' {
        $null = Get-WinOpsAuditComputer -ComputerName 'srv-a'
        $script:engineAsked.ThrottleLimit | Should -Be 8
        $script:engineAsked.TimeoutSeconds | Should -Be 60
        $script:engineAsked.Parameters.TimeoutSeconds | Should -Be 60
        $script:engineAsked.Parameters.Credential | Should -BeNullOrEmpty
        $null = Get-WinOpsAuditComputer -ComputerName 'srv-a' -ThrottleLimit 2 -TimeoutSeconds 15
        $script:engineAsked.ThrottleLimit | Should -Be 2
        $script:engineAsked.TimeoutSeconds | Should -Be 15
    }

    It 'hands a credential to the engine as the same object' {
        $credential = Get-RandomCredential
        $null = Get-WinOpsAuditComputer -ComputerName 'srv-a' -Credential $credential
        [object]::ReferenceEquals($script:engineAsked.Parameters.Credential, $credential) | Should -BeTrue
    }

    It 'can be exported to a report, one row per computer' {
        $path = Join-Path $TestDrive 'computers.html'
        Get-WinOpsAuditComputer -ComputerName 'srv-a', 'down-1' | Export-WinOpsAuditReport -Path $path
        $html = Get-Content -LiteralPath $path -Raw
        $html | Should -Match 'Computers audited'
        $html | Should -Match ([regex]::Escape('<span class="tag tone-medium">NoResponse</span>'))
        $html | Should -Match ([regex]::Escape('<span class="tag tone-ok">Ok</span>'))
    }

    It 'stops before reaching anything when not on Windows' {
        Mock -ModuleName WinOpsAudit Test-WindowsHost { $false }
        { Get-WinOpsAuditComputer -ComputerName 'srv-a' } | Should -Throw -ErrorId 'WindowsOnly,Get-WinOpsAuditComputer'
        Should -Invoke -ModuleName WinOpsAudit Get-ParallelResult -Times 0 -Exactly
    }

    It 'rejects a limit or a timeout out of range, and a credential with a secret' {
        { Get-WinOpsAuditComputer -ComputerName 'srv-a' -ThrottleLimit 0 } | Should -Throw -ErrorId 'ParameterArgumentValidationError,Get-WinOpsAuditComputer'
        { Get-WinOpsAuditComputer -ComputerName 'srv-a' -ThrottleLimit 65 } | Should -Throw -ErrorId 'ParameterArgumentValidationError,Get-WinOpsAuditComputer'
        { Get-WinOpsAuditComputer -ComputerName 'srv-a' -TimeoutSeconds 0 } | Should -Throw -ErrorId 'ParameterArgumentValidationError,Get-WinOpsAuditComputer'
        { Get-WinOpsAuditComputer -ComputerName 'srv-a' -Credential (Get-RandomCredential) -SecretName 'audit' } |
            Should -Throw -ErrorId 'AmbiguousParameterSet,Get-WinOpsAuditComputer'
    }
}

Describe 'Get-WinOpsAuditComputer with -SecretName (@cmdlet.computer, @remote.credential)' {
    BeforeEach {
        Mock -ModuleName WinOpsAudit Test-WindowsHost { $true }
        Mock -ModuleName WinOpsAudit Get-ParallelResult { $script:engineAsked = $PesterBoundParameters }
        Mock -ModuleName WinOpsAudit Find-SecretCommand { Get-Command -Name Get-TestSecret }
        $script:storedCredential = Get-RandomCredential
        $script:secretAsked = $null
        $script:engineAsked = $null
    }

    It 'reads the credential from the vault once, and hands it to the engine as it is' {
        $null = Get-WinOpsAuditComputer -ComputerName 'srv-a', 'srv-b' -SecretName 'audit' -Vault 'AuditVault'
        $script:secretAsked.Name | Should -Be 'audit'
        $script:secretAsked.Vault | Should -Be 'AuditVault'
        [object]::ReferenceEquals($script:engineAsked.Parameters.Credential, $script:storedCredential) | Should -BeTrue
        Should -Invoke -ModuleName WinOpsAudit Find-SecretCommand -Times 1 -Exactly
    }

    It 'stops with a clear error when SecretManagement is not installed, before reaching anything' {
        Mock -ModuleName WinOpsAudit Find-SecretCommand { }
        $failure = { Get-WinOpsAuditComputer -ComputerName 'srv-a' -SecretName 'audit' } |
            Should -Throw -ErrorId 'SecretManagementNotFound,Get-WinOpsAuditComputer' -PassThru
        $failure.Exception.Message | Should -Match 'Microsoft\.PowerShell\.SecretManagement'
        $failure.Exception.Message | Should -Match '-Credential'
        Should -Invoke -ModuleName WinOpsAudit Get-ParallelResult -Times 0 -Exactly
    }

    It 'stops when the secret cannot be read, and says which one and where' {
        $failure = { Get-WinOpsAuditComputer -ComputerName 'srv-a' -SecretName 'nope' -Vault 'AuditVault' } |
            Should -Throw -ErrorId 'SecretNotRead,Get-WinOpsAuditComputer' -PassThru
        $failure.Exception.Message | Should -Be "Could not read the secret 'nope' in the vault 'AuditVault': The secret nope was not found."
        $failure.TargetObject | Should -Be 'nope'
        Should -Invoke -ModuleName WinOpsAudit Get-ParallelResult -Times 0 -Exactly
    }

    It 'stops when the secret is not a credential, without showing what it holds' {
        $failure = { Get-WinOpsAuditComputer -ComputerName 'srv-a' -SecretName 'pin' } |
            Should -Throw -ErrorId 'SecretNotCredential,Get-WinOpsAuditComputer' -PassThru
        $failure.Exception.Message | Should -Match "^The secret 'pin' is a SecureString, not a credential"
        $failure.Exception.Message | Should -Not -Match ([regex]::Escape($script:storedCredential.GetNetworkCredential().Password))
        Should -Invoke -ModuleName WinOpsAudit Get-ParallelResult -Times 0 -Exactly
    }
}

Describe 'Get-WinOpsAuditComputer with the real engine (@cmdlet.computer, @remote.credential)' {
    BeforeEach {
        Mock -ModuleName WinOpsAudit Test-WindowsHost { $true }
        Mock -ModuleName WinOpsAudit Find-SecretCommand { Get-Command -Name Get-TestSecret }
        $script:storedCredential = Get-RandomCredential
    }

    It 'never writes the password, even with -Verbose and a computer that fails' {
        # The work fails on every computer: on Linux there is no CIM, and on Windows the name
        # does not exist (.invalid never resolves). Every message is searched for the password.
        $output = @(Get-WinOpsAuditComputer -ComputerName 'no-such-computer.invalid' -SecretName 'audit' -TimeoutSeconds 30 -Verbose 4>&1)
        $result = $output | Where-Object { $_.PSObject.TypeNames -contains 'WinOpsAudit.ComputerAudit' }
        $result.Status | Should -BeIn 'Error', 'NoResponse'
        $text = ($output | ForEach-Object { if ($_ -is [System.Management.Automation.VerboseRecord]) { $_.Message } else { $_ | Format-List * | Out-String } }) -join "`n"
        $text | Should -Match 'as audit\.reader'
        $text | Should -Not -Match ([regex]::Escape($script:storedCredential.GetNetworkCredential().Password))
    }
}

Describe 'The code (@remote.credential)' {
    It 'never makes a password out of text, nor reads one out as text' {
        $files = @(Get-ChildItem -Path (Join-Path $PSScriptRoot '../src') -Recurse -Include '*.ps1', '*.psm1')
        $found = foreach ($file in $files) {
            $tree = [System.Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref] $null, [ref] $null)
            $tree.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] -and
                    $node.GetCommandName() -in 'ConvertTo-SecureString', 'Get-Credential' }, $true) |
                ForEach-Object { "$($file.Name): $($_.GetCommandName())" }
            $tree.FindAll({ param($node) $node -is [System.Management.Automation.Language.TypeExpressionAst] -and
                    $node.TypeName.FullName -match 'NetworkCredential$' }, $true) |
                ForEach-Object { "$($file.Name): [$($_.TypeName.FullName)]" }
            $tree.FindAll({ param($node) $node -is [System.Management.Automation.Language.InvokeMemberExpressionAst] -and
                    "$($node.Member)" -in 'AppendChar', 'SecureStringToBSTR', 'SecureStringToGlobalAllocUnicode', 'PtrToStringAuto', 'PtrToStringBSTR', 'PtrToStringUni' }, $true) |
                ForEach-Object { "$($file.Name): .$($_.Member)()" }
        }
        $files.Count | Should -BeGreaterThan 10
        $found | Should -BeNullOrEmpty -Because 'a password only ever travels as a SecureString inside a PSCredential'
    }
}

Describe 'Over WinRM, against this computer' -Tag 'Remote' {
    BeforeAll {
        $remoteFile = Join-Path $PSScriptRoot '../out/remote/remote.json'
        if (-not (Test-Path -LiteralPath $remoteFile)) {
            throw "Nothing to reach over WinRM: $remoteFile does not exist. On a GitHub Actions Windows runner, prepare it with: ./build.ps1 -Task RemoteUp"
        }
        $remote = Get-Content -LiteralPath $remoteFile -Raw | ConvertFrom-Json
    }

    It 'audits this computer over WinRM with the credential from a SecretManagement vault, next to one that does not exist (@remote.cim, @remote.credential)' {
        $audit = @(Get-WinOpsAuditComputer -ComputerName $remote.computerName, 'no-such-computer.invalid' -SecretName $remote.secretName -Vault $remote.vault)
        $audit.Count | Should -Be 2
        $here = $audit | Where-Object ComputerName -EQ $remote.computerName
        $here.Status | Should -Be 'Ok' -Because $here.Reason
        $here.Inventory.ComputerName | Should -Be ([System.Environment]::MachineName)
        $here.Inventory.OperatingSystem | Should -BeLike '*Windows*'
        $here.Inventory.CoreCount | Should -BeGreaterThan 0
        $nowhere = $audit | Where-Object ComputerName -EQ 'no-such-computer.invalid'
        $nowhere.Status | Should -Be 'NoResponse' -Because $nowhere.Reason
    }

    It 'audits this computer over WinRM as the current user, with no credential given (@remote.cim, @remote.credential)' {
        # The runner's own user is an administrator of the runner, and localhost is trusted.
        $audit = Get-WinOpsAuditComputer -ComputerName $remote.computerName
        $audit.Status | Should -Be 'Ok' -Because $audit.Reason
        $audit.Inventory.ComputerName | Should -Be ([System.Environment]::MachineName)
    }

    It 'tells a wrong password apart from a computer that does not answer (@remote.cim)' {
        $wrong = Get-RandomCredential -UserName $remote.userName
        $audit = Get-WinOpsAuditComputer -ComputerName $remote.computerName -Credential $wrong
        $audit.Status | Should -Be 'AccessDenied' -Because $audit.Reason
        $audit.Inventory | Should -BeNullOrEmpty
    }

    It 'says so when a computer is not in TrustedHosts, outside a domain (@remote.cim)' {
        # RemoteUp trusts localhost and *.invalid only. WinRM refuses this name before looking it
        # up, so it is neither a computer that does not answer nor one that refused: an Error
        # whose reason is WinRM's own, which names the setting to change.
        $audit = Get-WinOpsAuditComputer -ComputerName 'not-trusted.example' -SecretName $remote.secretName -Vault $remote.vault
        $audit.Status | Should -Be 'Error' -Because $audit.Reason
        $audit.Reason | Should -Match 'TrustedHosts'
        $audit.Inventory | Should -BeNullOrEmpty
    }
}
