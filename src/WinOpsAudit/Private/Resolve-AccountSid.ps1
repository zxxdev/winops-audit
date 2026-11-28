function Resolve-AccountSid {
    <#
    .SYNOPSIS
    Says what kind of account a SID is (user, group, computer...) and its name.

    .DESCRIPTION
    Private helper, Windows only. Asks Windows with LookupAccountSid, the call the Security tab
    makes: it knows local and domain accounts, and caches what it learns. One SID at a time, on
    purpose: listing every account of a domain (Win32_Account with no filter) to find a few
    would be slow and heavy. The caller keeps the answers, so each SID is looked up once.

    A SID that Windows cannot map (an account that was deleted, or a domain that does not
    answer) comes back as Unknown, with no name: it is never taken for a user. The tests
    replace this helper.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [string] $Sid
    )

    if (-not ('WinOpsAudit.AccountLookup' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Text;

namespace WinOpsAudit
{
    public static class AccountLookup
    {
        [DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern bool LookupAccountSid(string systemName, byte[] sid, StringBuilder name,
            ref int nameLength, StringBuilder domainName, ref int domainNameLength, out int use);

        // Returns the SID_NAME_USE of the account (1 user, 2 group, 4 alias...), or 0 when
        // Windows cannot map the SID; then error holds the Win32 error code.
        public static int Lookup(byte[] sid, out string name, out int error)
        {
            int nameLength = 256, domainLength = 256, use;
            error = 0;
            for (int attempt = 0; attempt < 2; attempt++)
            {
                var nameBuffer = new StringBuilder(nameLength);
                var domainBuffer = new StringBuilder(domainLength);
                if (LookupAccountSid(null, sid, nameBuffer, ref nameLength, domainBuffer, ref domainLength, out use))
                {
                    error = 0;
                    name = domainBuffer.Length > 0 ? domainBuffer + "\\" + nameBuffer : nameBuffer.ToString();
                    return use;
                }
                error = Marshal.GetLastWin32Error();
                // 122, ERROR_INSUFFICIENT_BUFFER: the lengths now say how much room is needed.
                if (error != 122) break;
            }
            name = null;
            return 0;
        }
    }
}
'@
    }

    $identifier = [System.Security.Principal.SecurityIdentifier]::new($Sid)
    $bytes = [byte[]]::new($identifier.BinaryLength)
    $identifier.GetBinaryForm($bytes, 0)
    $name = $null
    $lookupError = 0
    $use = [WinOpsAudit.AccountLookup]::Lookup($bytes, [ref] $name, [ref] $lookupError)
    if ($use -eq 0) {
        # 1332, ERROR_NONE_MAPPED: no account has this SID any more.
        Write-Verbose "No account found for $Sid (Windows error $lookupError)."
    }

    # SID_NAME_USE: 1 user, 2 domain group, 3 domain, 4 alias (a local group, such as
    # BUILTIN\Users), 5 well-known group (Everyone, SYSTEM, CREATOR OWNER), 6 deleted account,
    # 7 invalid, 8 unknown, 9 computer, 10 integrity label, 11 logon session.
    $type = switch ($use) {
        1 { 'User' }
        2 { 'Group' }
        4 { 'Group' }
        5 { 'WellKnown' }
        9 { 'Computer' }
        { $_ -in 0, 6, 7, 8 } { 'Unknown' }
        default { 'Other' }
    }
    [pscustomobject]@{
        Name        = $name
        AccountType = $type
    }
}
