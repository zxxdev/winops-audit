function Find-SecretCommand {
    <#
    .SYNOPSIS
    Finds Get-Secret, from the Microsoft.PowerShell.SecretManagement module, or nothing.

    .DESCRIPTION
    Private helper. SecretManagement is optional: the module installs and works without it, and
    only -SecretName needs it. A function of its own, so the tests can pretend it is missing,
    or put a vault of their own behind it.
    #>
    [CmdletBinding()]
    [OutputType([System.Management.Automation.CommandInfo])]
    param()

    Get-Command -Name 'Get-Secret' -Module 'Microsoft.PowerShell.SecretManagement' -ErrorAction Ignore |
        Select-Object -First 1
}
