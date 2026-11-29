# The LDAP helpers, without a directory: what they check before connecting, and what they say
# when nothing answers. They run on Linux and on Windows. What they do against a real directory
# is in Lab.Tests.ps1, against the test lab.

# Variables set in BeforeAll are read in the It blocks, which the analyzer does not follow.
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester: set in BeforeAll, read in It.')]
param()

BeforeAll {
    $manifest = Join-Path $PSScriptRoot '../src/WinOpsAudit/WinOpsAudit.psd1'
    Import-Module $manifest -Force

    $password = [System.Net.NetworkCredential]::new('', 'not-a-real-password').SecurePassword
    $credential = [pscredential]::new('nobody@contoso.test', $password)

    # A port on 127.0.0.1 where nothing listens: taken from the system, then let go.
    $listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, 0)
    $listener.Start()
    $closedPort = $listener.LocalEndpoint.Port
    $listener.Stop()
}

AfterAll {
    Remove-Module WinOpsAudit -ErrorAction Ignore
}

Describe 'Connect-LdapDirectory' {
    It 'checks the CA folder before it connects to anything' {
        $parameters = @{ Credential = $credential; Folder = Join-Path $TestDrive 'no-such-folder' }
        $problem = {
            InModuleScope WinOpsAudit -Parameters $parameters {
                Connect-LdapDirectory -Server 'dc1.contoso.test' -Credential $Credential -TrustedCertificateDirectory $Folder
            }
        } | Should -Throw -PassThru
        if ($IsWindows) {
            # The LDAP library of Windows has no such setting: the CA goes in the Windows store.
            $problem.Exception | Should -BeOfType [System.PlatformNotSupportedException]
        } else {
            $problem.Exception | Should -BeOfType [System.IO.DirectoryNotFoundException]
            $problem.Exception.Message | Should -BeLike '*no-such-folder*'
        }
    }

    It 'says that the server may not answer or its certificate may not be trusted, when the connection fails' {
        $parameters = @{ Credential = $credential; Port = $closedPort }
        $problem = {
            InModuleScope WinOpsAudit -Parameters $parameters {
                Connect-LdapDirectory -Server '127.0.0.1' -Port $Port -Credential $Credential -TimeoutSeconds 5
            }
        } | Should -Throw -PassThru
        $problem.Exception | Should -BeOfType [System.DirectoryServices.Protocols.LdapException]
        $problem.Exception.ErrorCode | Should -Be 81
        $problem.Exception.Message | Should -BeLike "Cannot open LDAPS to 127.0.0.1:$closedPort.*nothing answers*not trusted*"
    }
}
