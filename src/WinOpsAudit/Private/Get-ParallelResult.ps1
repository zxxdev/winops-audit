function Get-ParallelResult {
    <#
    .SYNOPSIS
    Runs a script block once per target, a few at a time, and returns one result per target.

    .DESCRIPTION
    Private helper: the engine behind the cmdlets that reach many computers (ADR 0008). Each
    target runs in a runspace of a pool that this call owns and closes, with this module loaded
    into it. The script block is bound to the module there, so it can call the private helpers
    too: a runspace starts empty, and an import alone would only show the public cmdlets.

    - At most ThrottleLimit targets are worked on at once; the next one starts when one ends.
    - A target that runs longer than TimeoutSeconds is marked TimedOut and asked to stop, and the
      engine goes on without waiting for it: a call stuck in the network may not stop when asked.
      It no longer counts against the limit, and the pool grows by one runspace so that the
      targets left keep their pace.
    - A target that fails never stops the others: its error becomes the Status and the Reason of
      its result (ConvertTo-TargetFailure). Errors it writes without failing go to the Reason.
    - Results come out as each target ends, not in the order given: each one names its target.
    - When the caller stops (Ctrl+C, or Select-Object -First), the work still running is asked to
      stop and the pool is closed in the background.

    The values in Parameters reach every runspace as they are, never copied or turned into
    text, because the runspaces live in this same process. A credential stays a credential.
    #>
    [CmdletBinding()]
    [OutputType('WinOpsAudit.TargetResult')]
    param(
        # The targets, one run of the script block each, started in this order.
        [Parameter(Mandatory)]
        [string[]] $Target,

        # Called as: & $ScriptBlock -Target <one target> @Parameters, in the module's scope.
        [Parameter(Mandatory)]
        [scriptblock] $ScriptBlock,

        [hashtable] $Parameters = @{},

        [ValidateRange(1, 64)]
        [int] $ThrottleLimit = 8,

        [ValidateRange(1, 86400)]
        [int] $TimeoutSeconds = 60
    )

    # What each runspace runs. A script block belongs to the runspace that made it, so the work
    # travels as text and is made again on the other side, bound to the module. A failure is
    # kept whole (its category and its exceptions) in the target's own Outcome table.
    $runner = {
        param($ModuleName, $WorkText, $Target, $Parameters, $Outcome)
        $module = Get-Module -Name $ModuleName
        $work = $module.NewBoundScriptBlock([scriptblock]::Create($WorkText))
        try {
            & $work -Target $Target @Parameters
        } catch {
            $Outcome.Failure = $_
        }
    }.ToString()

    $module = $ExecutionContext.SessionState.Module
    $state = [System.Management.Automation.Runspaces.InitialSessionState]::CreateDefault2()
    # The same module the caller already loaded: a hosted runspace may start with a policy that
    # would refuse its files. Only this runspace, in memory. Policies only exist on Windows:
    # elsewhere, setting one makes the pool fail to open.
    if ($IsWindows) {
        $state.ExecutionPolicy = [Microsoft.PowerShell.ExecutionPolicy]::Bypass
    }
    $state.ImportPSModule([string[]] @(Join-Path $module.ModuleBase "$($module.Name).psd1"))
    # The pool gets PowerShell's default host, with no user interface, not this session's: the
    # work cannot prompt, so it fails instead of waiting for an answer nobody will type.
    $pool = [runspacefactory]::CreateRunspacePool($state)
    [void] $pool.SetMaxRunspaces($ThrottleLimit)
    $pool.Open()

    $timeout = [timespan]::FromSeconds($TimeoutSeconds)
    $waiting = [System.Collections.Generic.Queue[string]]::new([string[]] $Target)
    $running = [System.Collections.Generic.List[object]]::new()
    $abandoned = [System.Collections.Generic.List[object]]::new()

    # The result of one target, from its job and what came out of it.
    $resultOf = {
        param($job, [string] $status, [string] $reason, [object[]] $output)
        [pscustomobject]@{
            PSTypeName = 'WinOpsAudit.TargetResult'
            Target     = $job.Target
            Status     = $status
            Reason     = $reason
            StartedAt  = $job.StartedAt
            Duration   = $job.Clock.Elapsed
            Output     = $output
        }
    }

    try {
        while ($waiting.Count -or $running.Count) {
            while ($waiting.Count -and $running.Count -lt $ThrottleLimit) {
                $name = $waiting.Dequeue()
                $shell = [powershell]::Create()
                $shell.RunspacePool = $pool
                $outcome = @{ Failure = $null }
                [void] $shell.AddScript($runner).AddParameters(@{
                        ModuleName = $module.Name
                        WorkText   = $ScriptBlock.ToString()
                        Target     = $name
                        Parameters = $Parameters
                        Outcome    = $outcome
                    })
                $running.Add([pscustomobject]@{
                        Target    = $name
                        Shell     = $shell
                        Outcome   = $outcome
                        StartedAt = [datetime]::UtcNow
                        Clock     = [System.Diagnostics.Stopwatch]::StartNew()
                        Handle    = $shell.BeginInvoke()
                    })
                Write-Verbose "${name}: started ($($running.Count) running, $($waiting.Count) waiting)."
            }

            # Wait until one ends or the nearest deadline, but never long, so that Ctrl+C is
            # seen between waits.
            $left = ($running | ForEach-Object { ($timeout - $_.Clock.Elapsed).TotalMilliseconds } |
                    Measure-Object -Minimum).Minimum
            $wait = [int][math]::Max(0, [math]::Min(200, [math]::Ceiling($left)))
            $handles = [System.Threading.WaitHandle[]] @($running | ForEach-Object { $_.Handle.AsyncWaitHandle })
            [void] [System.Threading.WaitHandle]::WaitAny($handles, $wait)

            foreach ($job in @($running)) {
                if ($job.Handle.IsCompleted) {
                    $job.Clock.Stop()
                    [void] $running.Remove($job)
                    $output = @()
                    $failure = $null
                    try {
                        $output = @($job.Shell.EndInvoke($job.Handle))
                        $failure = $job.Outcome.Failure
                    } catch {
                        # The runner itself failed, for example when the module could not load.
                        $failure = $_
                    }
                    if ($failure) {
                        $verdict = ConvertTo-TargetFailure -ErrorRecord $failure
                        $result = & $resultOf $job $verdict.Status $verdict.Reason $output
                    } else {
                        # Errors written along the way do not make the target fail, but are said.
                        $messages = @($job.Shell.Streams.Error | ForEach-Object { "$($_.Exception.Message)".Trim() } | Where-Object { $_ })
                        $reason = if ($messages) { $messages -join ' ' } else { $null }
                        $result = & $resultOf $job 'Ok' $reason $output
                    }
                    $job.Shell.Dispose()
                    Write-Verbose ('{0}: {1} in {2:N1} s.' -f $job.Target, $result.Status, $result.Duration.TotalSeconds)
                    $result
                } elseif ($job.Clock.Elapsed -ge $timeout) {
                    $job.Clock.Stop()
                    [void] $running.Remove($job)
                    # Asked to stop, not waited for. Its runspace stays busy until it really
                    # stops, so the pool gets one more for the targets left.
                    [void] $job.Shell.BeginStop($null, $null)
                    $abandoned.Add($job)
                    [void] $pool.SetMaxRunspaces($pool.GetMaxRunspaces() + 1)
                    Write-Verbose "$($job.Target): no answer within $TimeoutSeconds s, left behind."
                    & $resultOf $job 'TimedOut' "No result after $TimeoutSeconds s." @()
                }
            }
        }
    } finally {
        # Also when the caller stops early: nothing keeps running for a result nobody reads.
        foreach ($job in $running) {
            [void] $job.Shell.BeginStop($null, $null)
        }
        $busy = @($running) + @($abandoned | Where-Object { -not $_.Handle.IsCompleted })
        if ($busy.Count) {
            # Closing waits for the work to stop, and work stuck in a call may not: close in
            # the background instead of hanging here.
            [void] $pool.BeginClose($null, $null)
        } else {
            foreach ($job in $abandoned) {
                $job.Shell.Dispose()
            }
            $pool.Dispose()
        }
    }
}
