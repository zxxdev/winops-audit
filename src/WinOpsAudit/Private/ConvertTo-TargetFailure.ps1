function ConvertTo-TargetFailure {
    <#
    .SYNOPSIS
    Says why a target failed, as one of four statuses and a one-line reason.

    .DESCRIPTION
    Private helper of the parallel engine (Get-ParallelResult). Tells apart the failures an
    administrator acts on differently:

    - TimedOut:     the target or the network gave up waiting.
    - AccessDenied: the target answered and refused the account: wrong password, no rights,
                    account disabled or locked out.
    - NoResponse:   nothing answered: a name that does not resolve, a computer that is off, a
                    firewall, WinRM not listening.
    - Error:        anything else. The reason says what.

    It looks at the error's category, at every exception inside it and at the HRESULT codes
    that Windows puts in them (in the error id, the exception or the CIM error data). The codes
    are compared as eight hexadecimal digits, the way Windows writes them (0x8007052E).
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [System.Management.Automation.ErrorRecord] $ErrorRecord
    )

    # WinHTTP and WS-Management (WinRM), DCOM and the network.
    $timeoutCodes = @(
        '80072EE2' # WinHTTP: the operation timed out
        '80338029' # WS-Management: the operation did not end within its timeout
        '800705B4' # This operation returned because the timeout period expired
    )
    $accessCodes = @(
        '80070005' # Access is denied
        '8007052E' # The user name or password is incorrect
        '80070532' # The password of this account has expired
        '80070533' # The account is disabled
        '80070775' # The account is locked out
        '8009030C' # The logon attempt failed
    )
    $noResponseCodes = @(
        '80338012' # WS-Management: the client cannot connect to the destination
        '80338126' # WinRM cannot complete the operation: check the name, the network and the firewall
        '80072EE7' # WinHTTP: the server name cannot be resolved
        '80072EFD' # WinHTTP: a connection with the server could not be established
        '80072EFE' # WinHTTP: the connection with the server was ended abnormally
        '800706BA' # The RPC server is unavailable
        '80070035' # The network path was not found
    )

    # Every error record and exception inside the failure, outermost first.
    $records = [System.Collections.Generic.List[System.Management.Automation.ErrorRecord]]::new()
    $exceptions = [System.Collections.Generic.List[System.Exception]]::new()
    $records.Add($ErrorRecord)
    $exception = $ErrorRecord.Exception
    while ($exception -and $exceptions.Count -lt 16) {
        $exceptions.Add($exception)
        if ($exception -is [System.Management.Automation.IContainsErrorRecord] -and $exception.ErrorRecord -and
            $exception.ErrorRecord -ne $ErrorRecord) {
            $records.Add($exception.ErrorRecord)
        }
        $exception = $exception.InnerException
    }

    $codes = @(
        foreach ($record in $records) {
            [regex]::Matches("$($record.FullyQualifiedErrorId)", '(?i)HRESULT 0x([0-9a-f]{8})') |
                ForEach-Object { $_.Groups[1].Value.ToUpperInvariant() }
        }
        foreach ($item in $exceptions) {
            '{0:X8}' -f $item.HResult
            # A CimException carries the code Windows gave in its error data. Read by name, so
            # this also runs where the CIM types do not exist.
            $data = $item.PSObject.Properties['ErrorData']
            if ($data -and $data.Value) {
                $code = $data.Value.PSObject.Properties['CimInstanceProperties']
                if ($code -and $code.Value -and $code.Value['error_Code']) {
                    $value = [uint32] $code.Value['error_Code'].Value
                    # WinRM often gives the plain Windows error (5 for access denied), which is
                    # the HRESULT 0x8007xxxx of the lists.
                    if ($value -lt 0x10000) {
                        $value = $value -bor 0x80070000
                    }
                    '{0:X8}' -f $value
                }
            }
        }
    )
    $categories = @($records | ForEach-Object { "$($_.CategoryInfo.Category)" })
    $types = @($exceptions | ForEach-Object { $_.GetType().FullName })

    $found = $categories + $types + $codes
    $any = {
        param([string[]] $signs)
        @($found | Where-Object { $_ -in $signs }).Count -gt 0
    }
    # In this order: a timeout first, because a refusal or a lost connection can come with one.
    $timedOut = & $any (@('OperationTimeout', 'System.TimeoutException') + $timeoutCodes)
    $refusals = 'PermissionDenied', 'SecurityError', 'System.UnauthorizedAccessException', 'System.Security.Authentication.AuthenticationException'
    $refused = & $any ($refusals + $accessCodes)
    $unanswered = & $any (@('ConnectionError', 'System.Net.Sockets.SocketException') + $noResponseCodes)
    $status = if ($timedOut) {
        'TimedOut'
    } elseif ($refused) {
        'AccessDenied'
    } elseif ($unanswered) {
        'NoResponse'
    } else {
        'Error'
    }

    # The message PowerShell itself would show, on one line.
    $message = if ($ErrorRecord.ErrorDetails -and $ErrorRecord.ErrorDetails.Message) {
        $ErrorRecord.ErrorDetails.Message
    } else {
        $ErrorRecord.Exception.Message
    }
    [pscustomobject]@{
        Status = $status
        Reason = ($message -replace '\s+', ' ').Trim()
    }
}
