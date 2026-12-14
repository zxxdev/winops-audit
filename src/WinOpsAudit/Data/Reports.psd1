@{
    # How the report layer handles each kind of object the module returns. Export-WinOpsAuditReport
    # takes only these; Compare-WinOpsAuditReport matches them with these keys.
    #
    # Title:   what a report calls a section of these objects.
    # Key:     the properties that say which object it is, so the same object is found in two
    #          runs. A dotted name reaches inside a property (Evidence.GroupSid).
    # Ignore:  properties that are not a change when they differ: the time and place of the
    #          check, counts of days that grow every day by themselves, and text written from
    #          the other properties. A dotted name ignores that one property inside.
    # Name:    the property a person knows the object by (an account, a path), shown for a change.
    # Columns: what the HTML table shows. JSON and CSV keep every property.
    # Changes: for findings only, the colour of a change in a difference report: a finding
    #          that appears is bad news (red), one that goes is good news (green). For the other
    #          kinds, adding or removing is neither, and the change is shown in a neutral colour.
    Types  = @{
        'WinOpsAudit.AccountFinding'          = @{
            Title   = 'Active Directory findings'
            Name    = 'Identity'
            Key     = @('Domain', 'Rule', 'DistinguishedName', 'Evidence.GroupSid')
            Ignore  = @('CheckedAt', 'Server', 'Detail', 'Evidence.DaysUnused', 'Evidence.PasswordAgeDays')
            Columns = @('Severity', 'Rule', 'Identity', 'ObjectClass', 'Enabled', 'Detail')
            Changes = @{ Added = 'high'; Removed = 'ok'; Changed = 'medium' }
        }
        'WinOpsAudit.FolderPermissionFinding' = @{
            Title   = 'Folder permission findings'
            Name    = 'Path'
            Key     = @('ComputerName', 'Path', 'Rule', 'Sid', 'AppliesTo')
            Ignore  = @('Detail')
            Columns = @('Severity', 'Rule', 'Path', 'Identity', 'Rights', 'AppliesTo', 'Detail')
            Changes = @{ Added = 'high'; Removed = 'ok'; Changed = 'medium' }
        }
        'WinOpsAudit.Certificate'             = @{
            Title   = 'Certificates in the stores'
            Name    = 'Subject'
            Key     = @('ComputerName', 'Store', 'Thumbprint')
            Ignore  = @('DaysLeft')
            Columns = @('Status', 'DaysLeft', 'NotAfter', 'Store', 'Subject', 'Findings')
        }
        'WinOpsAudit.TlsCertificate'          = @{
            Title   = 'Certificates of TLS servers'
            Name    = 'ComputerName'
            Key     = @('ComputerName', 'Port')
            Ignore  = @('DaysLeft')
            Columns = @('Status', 'ComputerName', 'Port', 'DaysLeft', 'NotAfter', 'ChainStatus', 'Findings')
        }
        'WinOpsAudit.Inventory'               = @{
            Title   = 'Inventory'
            Name    = 'ComputerName'
            Key     = @('ComputerName')
            Ignore  = @()
            Columns = @('ComputerName', 'OperatingSystem', 'OSVersion', 'Model', 'MemoryGB', 'LastBootUpTime', 'UpdateCount', 'LastUpdateInstalledOn')
        }
        'WinOpsAudit.Update'                  = @{
            Title   = 'Installed updates'
            Name    = 'HotFixId'
            Key     = @('ComputerName', 'HotFixId')
            Ignore  = @()
            Columns = @('ComputerName', 'HotFixId', 'Description', 'InstalledOn')
        }
        'WinOpsAudit.Software'                = @{
            Title   = 'Installed software'
            Name    = 'Name'
            Key     = @('ComputerName', 'Scope', 'Architecture', 'UninstallKey')
            Ignore  = @()
            Columns = @('ComputerName', 'Name', 'Version', 'Publisher', 'Architecture', 'Scope')
        }
        # One per computer of Get-WinOpsAuditComputer: whether it could be read. Its inventory
        # is a kind of its own: to compare inventories, export .Inventory as well.
        'WinOpsAudit.ComputerAudit'           = @{
            Title   = 'Computers audited'
            Name    = 'ComputerName'
            Key     = @('ComputerName')
            Ignore  = @('Reason', 'CheckedAt', 'Duration', 'Inventory')
            Columns = @('Status', 'ComputerName', 'Reason')
        }
        'WinOpsAudit.Rule'                    = @{
            Title   = 'Audit rules'
            Name    = 'Id'
            Key     = @('Id')
            Ignore  = @()
            Columns = @('Id', 'Area', 'Severity', 'Title', 'Status')
        }
        'WinOpsAudit.ReportChange'            = @{
            Title   = 'Changes between two runs'
            Name    = 'Name'
            Key     = @('Type', 'Key', 'Change')
            Ignore  = @('ReferenceCreatedAt', 'DifferenceCreatedAt')
            Columns = @('Change', 'Severity', 'Rule', 'Name', 'Summary', 'Section')
        }
    }

    # The column headings of the HTML report, where the property name is not plain English.
    Labels = @{
        ObjectClass           = 'Object class'
        DaysLeft              = 'Days left'
        NotAfter              = 'Expires'
        MemoryGB              = 'Memory (GB)'
        OperatingSystem       = 'Operating system'
        OSVersion             = 'OS version'
        LastBootUpTime        = 'Last boot'
        UpdateCount           = 'Updates'
        LastUpdateInstalledOn = 'Last update'
        ComputerName          = 'Computer'
        HotFixId              = 'Update'
        InstalledOn           = 'Installed'
        AppliesTo             = 'Applies to'
        ChainStatus           = 'Chain'
        Summary               = 'Detail'
    }
}
