function Search-LdapDirectory {
    <#
    .SYNOPSIS
    Searches the directory and returns one object per entry, asking for the results in pages.

    .DESCRIPTION
    Private helper: the only LDAP request the module sends is this search. It never adds,
    changes or deletes anything (ADR 0001); a test reads the code to make sure.

    It always asks for the results in pages (the paged results control), even for a small
    search: a domain controller stops answering a search after a limit (1,000 entries by default
    on Windows) unless the client pages, and a test lab is too small to show that. Each page is
    one request; the server returns a cookie that says where to go on, until it returns an empty
    one. -Verbose shows one line per page.

    Each entry becomes an object with DistinguishedName and one property per attribute asked
    for, in that order. A value is always an array of strings, empty when the entry does not have
    the attribute, so the caller never has to tell one value from many or a missing attribute
    from an empty one. Attributes that hold a SID (objectSid, sIDHistory) come from the server as
    bytes; they are returned as text, S-1-5-21-.... Other binary attributes are not supported.

    An empty -SearchBase with -Scope Base reads the root of the server (RootDSE), which says
    which domain it holds (defaultNamingContext).
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [System.DirectoryServices.Protocols.LdapConnection] $Connection,

        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string] $SearchBase,

        [Parameter(Mandatory)]
        [string] $Filter,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string[]] $Property,

        [ValidateSet('Base', 'OneLevel', 'Subtree')]
        [string] $Scope = 'Subtree',

        [ValidateRange(1, 1000)]
        [int] $PageSize = 500
    )

    $sidAttributes = 'objectSid', 'sIDHistory'
    $request = [System.DirectoryServices.Protocols.SearchRequest]::new(
        $SearchBase, $Filter, [System.DirectoryServices.Protocols.SearchScope]$Scope, $Property)
    $paging = [System.DirectoryServices.Protocols.PageResultRequestControl]::new($PageSize)
    $null = $request.Controls.Add($paging)

    $page = 0
    do {
        $response = [System.DirectoryServices.Protocols.SearchResponse]$Connection.SendRequest($request)
        $page++
        Write-Verbose "Page ${page}: $($response.Entries.Count) entries."
        foreach ($entry in $response.Entries) {
            $object = [ordered]@{ DistinguishedName = $entry.DistinguishedName }
            foreach ($name in $Property) {
                $values = $entry.Attributes[$name]
                $object[$name] = [string[]]@(
                    if ($values -and $name -in $sidAttributes) {
                        foreach ($bytes in $values.GetValues([byte[]])) {
                            ConvertFrom-BinarySid -Bytes $bytes
                        }
                    } elseif ($values) {
                        $values.GetValues([string])
                    })
            }
            [pscustomobject]$object
        }
        $control = $response.Controls |
            Where-Object { $_ -is [System.DirectoryServices.Protocols.PageResultResponseControl] } |
            Select-Object -First 1
        # The ternary keeps the cookie a byte array; an if would unroll it, and a one-byte cookie
        # of 0x00 would then look like "no more pages".
        $cookie = $control ? $control.Cookie : $null
        $paging.Cookie = $cookie
    } while ($null -ne $cookie -and $cookie.Length -gt 0)
}
