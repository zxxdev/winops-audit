function Get-RemoteInventory {
    <#
    .SYNOPSIS
    Reads the inventory of one computer over WinRM, through a CIM session of its own.

    .DESCRIPTION
    Private helper: the work Get-WinOpsAuditComputer runs for each computer, in a runspace of
    the parallel engine. CIM over WinRM needs nothing installed on the computer read: WinRM is
    on by default in Windows Server, and only CIM classes are read through it, the same ones
    Get-WinOpsAuditInventory reads on this computer.

    The session is the only thing it opens, and it is always closed. Without a credential, the
    session uses the account running this, as Kerberos or NTLM allow. No error is caught here:
    the engine turns each one into the computer's status.
    #>
    [CmdletBinding()]
    [OutputType('WinOpsAudit.Inventory')]
    param(
        [Parameter(Mandatory)]
        [string] $ComputerName,

        [pscredential] $Credential,

        # How long each CIM operation may take, so that WinRM gives up on its own too.
        [Parameter(Mandatory)]
        [int] $TimeoutSeconds
    )

    $connect = @{ ComputerName = $ComputerName; OperationTimeoutSec = $TimeoutSeconds; ErrorAction = 'Stop' }
    if ($Credential) {
        $connect.Credential = $Credential
    }
    $session = New-CimSession @connect
    try {
        Get-WinOpsAuditInventory -CimSession $session
    } finally {
        Remove-CimSession -CimSession $session
    }
}
