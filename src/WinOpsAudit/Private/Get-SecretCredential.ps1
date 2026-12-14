function Get-SecretCredential {
    <#
    .SYNOPSIS
    Reads a credential from a SecretManagement vault, or stops the calling cmdlet with a clear
    error.

    .DESCRIPTION
    Private helper of -SecretName. The password never passes through text: Get-Secret returns
    the credential as it is stored, with its password as a SecureString, and it goes on as that
    object. The errors name the secret and the vault, never what the secret holds.

    Error ids: SecretManagementNotFound (the module is not installed), SecretNotRead (no such
    secret, the vault is locked, or any other failure of Get-Secret) and SecretNotCredential
    (the secret is something else, such as a single password).
    #>
    [CmdletBinding()]
    [OutputType([pscredential])]
    param(
        [Parameter(Mandatory)]
        [string] $Name,

        [string] $Vault,

        # The $PSCmdlet of the public cmdlet, so the error is reported as that cmdlet's.
        [Parameter(Mandatory)]
        [System.Management.Automation.PSCmdlet] $Cmdlet
    )

    $caller = $Cmdlet
    $stop = {
        param([string] $id, [System.Management.Automation.ErrorCategory] $category, [string] $message, [System.Exception] $inner)
        $exception = [System.InvalidOperationException]::new($message, $inner)
        $caller.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new($exception, $id, $category, $Name))
    }
    $where = if ($Vault) { " in the vault '$Vault'" } else { '' }

    $getSecret = Find-SecretCommand
    if (-not $getSecret) {
        & $stop 'SecretManagementNotFound' NotInstalled (
            '-SecretName reads the credential from SecretManagement, which is not installed. Install ' +
            'Microsoft.PowerShell.SecretManagement and a vault (such as Microsoft.PowerShell.SecretStore), ' +
            'store the credential with Set-Secret, or pass -Credential instead.') $null
    }

    $query = @{ Name = $Name; ErrorAction = 'Stop' }
    if ($Vault) {
        $query.Vault = $Vault
    }
    try {
        $secret = & $getSecret @query
    } catch {
        & $stop 'SecretNotRead' ReadError "Could not read the secret '$Name'${where}: $($_.Exception.Message)" $_.Exception
    }

    if ($secret -isnot [pscredential]) {
        $kind = if ($null -eq $secret) { 'nothing' } else { "a $($secret.GetType().Name)" }
        & $stop 'SecretNotCredential' InvalidType (
            "The secret '$Name'$where is $kind, not a credential: store a user name and a " +
            'password together, with Set-Secret -Secret (Get-Credential).') $null
    }
    $secret
}
