function Connect-LdapDirectory {
    <#
    .SYNOPSIS
    Opens an LDAPS connection to a domain controller and signs in.

    .DESCRIPTION
    Private helper: the only place the module connects to a directory. It uses the LDAP client
    of .NET (System.DirectoryServices.Protocols), which works on Windows and on Linux, instead
    of the ActiveDirectory module, which only exists on Windows and talks to a web service that
    Samba does not have (ADR 0005).

    Always LDAPS (LDAP inside TLS), and the server certificate is always checked: there is no
    switch to turn that off. A domain controller signed by a CA the system already trusts needs
    nothing more. A CA the system does not trust, such as the one of the test lab, is given with
    -TrustedCertificateDirectory: a folder with its certificate. That works on Linux, where the
    LDAP library reads the folder itself. On Windows the library has no such setting, so the
    CA has to be trusted in the Windows certificate store instead, and the parameter stops with
    an error rather than doing something else.

    With -Credential it signs in with that user's name and password (a simple bind, protected by
    the TLS). Without it, it signs in as the current user (Negotiate: Kerberos or NTLM).

    The connection only reads: Search-LdapDirectory is the only thing that uses it.
    #>
    [CmdletBinding()]
    [OutputType([System.DirectoryServices.Protocols.LdapConnection])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string] $Server,

        [ValidateRange(1, 65535)]
        [int] $Port = 636,

        [pscredential] $Credential,

        [string] $TrustedCertificateDirectory,

        [ValidateRange(1, 300)]
        [int] $TimeoutSeconds = 30
    )

    $identifier = [System.DirectoryServices.Protocols.LdapDirectoryIdentifier]::new($Server, $Port)
    $connection = [System.DirectoryServices.Protocols.LdapConnection]::new($identifier)
    try {
        $connection.Timeout = [timespan]::FromSeconds($TimeoutSeconds)
        $options = $connection.SessionOptions
        $options.ProtocolVersion = 3
        $options.SecureSocketLayer = $true
        # A referral points to another server; following it would connect somewhere nobody asked.
        $options.ReferralChasing = [System.DirectoryServices.Protocols.ReferralChasingOptions]::None

        if ($TrustedCertificateDirectory) {
            if ($IsWindows) {
                throw [System.PlatformNotSupportedException]::new(
                    '-TrustedCertificateDirectory only works on Linux and macOS. On Windows, trust the CA in the Windows certificate store instead.')
            }
            $directory = Resolve-Path -LiteralPath $TrustedCertificateDirectory -ErrorAction Ignore
            if (-not $directory -or -not (Test-Path -LiteralPath $directory -PathType Container)) {
                throw [System.IO.DirectoryNotFoundException]::new("The CA folder '$TrustedCertificateDirectory' does not exist.")
            }
            # The certificates in this folder replace the system's list for this connection only.
            $options.TrustedCertificatesDirectory = $directory.ProviderPath
            $options.StartNewTlsSessionContext()
        }

        if ($Credential) {
            $connection.AuthType = [System.DirectoryServices.Protocols.AuthType]::Basic
            $connection.Credential = $Credential.GetNetworkCredential()
        } else {
            $connection.AuthType = [System.DirectoryServices.Protocols.AuthType]::Negotiate
        }
        try {
            $connection.Bind()
        } catch {
            # 81 is what the LDAP library says for any failure to connect, a refused certificate
            # included; the bare "The LDAP server is unavailable" sends people the wrong way.
            $problem = $_.Exception
            if ($problem -is [System.Management.Automation.MethodInvocationException]) {
                $problem = $problem.InnerException
            }
            if ($problem -is [System.DirectoryServices.Protocols.LdapException] -and $problem.ErrorCode -eq 81) {
                throw [System.DirectoryServices.Protocols.LdapException]::new(81,
                    "Cannot open LDAPS to ${Server}:${Port}. Either nothing answers there, or the server certificate is not trusted or does not carry the name '$Server'.",
                    $problem)
            }
            throw
        }
        $connection
    } catch {
        $connection.Dispose()
        throw
    }
}
