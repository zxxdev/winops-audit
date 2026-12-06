function ConvertFrom-DirectoryEntry {
    <#
    .SYNOPSIS
    Reads what every Active Directory rule needs from an entry: name, SID, kind and state.

    .DESCRIPTION
    Private helper. Takes an entry as Search-LdapDirectory returns it (every attribute an array
    of strings, perhaps empty) and returns one object with:

      Name               sAMAccountName (app01$ for a computer)
      DistinguishedName
      Sid, Rid           objectSid as text, and its last number (512 for Domain Admins)
      ObjectClass        Computer, User, Group or Other, from objectClass: a computer is also a
                         user to LDAP, so computer is looked at first
      Flags              userAccountControl as a number, 0 when the entry has none (groups)
      Enabled            the AccountDisable flag is not set
      Entry              the entry itself, for the attributes only one rule reads

    An attribute the entry does not have reads as empty, so entries made by hand in the tests
    only need the attributes they are about.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory, ValueFromPipeline)]
        [pscustomobject] $Entry
    )

    begin {
        $disabled = (Get-DirectoryData).AccountFlags.AccountDisable
    }

    process {
        $first = {
            param([string] $Name)
            $property = $Entry.PSObject.Properties[$Name]
            if ($property) {
                @($property.Value) | Select-Object -First 1
            }
        }
        $flagsText = & $first 'userAccountControl'
        $flags = if ($flagsText) { [long]$flagsText } else { 0L }
        $sid = & $first 'objectSid'
        $classes = @(if ($Entry.PSObject.Properties['objectClass']) { $Entry.objectClass })
        $objectClass = if ($classes -contains 'computer') {
            'Computer'
        } elseif ($classes -contains 'user') {
            'User'
        } elseif ($classes -contains 'group') {
            'Group'
        } else {
            'Other'
        }

        [pscustomobject]@{
            Name              = & $first 'sAMAccountName'
            DistinguishedName = $Entry.DistinguishedName
            Sid               = $sid
            Rid               = if ($sid -match '-(\d+)$') { [long]$Matches[1] }
            ObjectClass       = $objectClass
            Flags             = $flags
            Enabled           = -not ($flags -band $disabled)
            Entry             = $Entry
        }
    }
}
