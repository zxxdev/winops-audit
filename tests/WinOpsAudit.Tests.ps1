BeforeAll {
    $manifest = Join-Path $PSScriptRoot '../src/WinOpsAudit/WinOpsAudit.psd1'
    Import-Module $manifest -Force
}

AfterAll {
    Remove-Module WinOpsAudit -ErrorAction Ignore
}

Describe 'The module' {
    It 'has a valid manifest' {
        $info = Test-ModuleManifest -Path $manifest
        $info.Name | Should -Be 'WinOpsAudit'
        $info.Version | Should -BeOfType [version]
    }

    It 'exports exactly the cmdlets the manifest lists' {
        $listed = (Import-PowerShellDataFile $manifest).FunctionsToExport | Sort-Object
        $exported = (Get-Command -Module WinOpsAudit).Name | Sort-Object
        $exported | Should -Be $listed
    }

    It 'keeps its helpers private' {
        $helpers = Get-ChildItem -Path (Join-Path $PSScriptRoot '../src/WinOpsAudit/Private') -Filter '*.ps1'
        $helpers.Count | Should -BeGreaterThan 0
        foreach ($helper in $helpers) {
            Get-Command -Module WinOpsAudit -Name $helper.BaseName -ErrorAction Ignore |
                Should -BeNullOrEmpty -Because "$($helper.BaseName) is a private helper"
        }
    }

    It 'is read-only: every exported cmdlet uses a verb that does not change anything' {
        $readOnly = 'Get', 'Test', 'Find', 'Export', 'Compare', 'Measure', 'Search', 'Resolve'
        foreach ($command in Get-Command -Module WinOpsAudit) {
            $command.Verb | Should -BeIn $readOnly -Because "$($command.Name) must not change anything"
        }
    }

    It 'is read-only inside too: the code calls no command or method that changes anything' {
        # Commands by verb, with the few that only write to the pipeline or the screen, build
        # something in memory, or say which functions the module makes public. Methods by name: the ones that write permissions, files or the
        # registry. Reads the syntax tree of every file of the module, so comments do not count.
        $writingVerbs = 'Set', 'New', 'Remove', 'Rename', 'Move', 'Copy', 'Clear', 'Add', 'Out', 'Export',
        'Install', 'Uninstall', 'Register', 'Unregister', 'Enable', 'Disable', 'Start', 'Stop', 'Restart',
        'Grant', 'Revoke', 'Reset', 'Update', 'Save', 'Publish', 'Write', 'Invoke', 'Edit', 'Lock', 'Unlock'
        $harmless = 'Write-Error', 'Write-Warning', 'Write-Verbose', 'Write-Debug', 'Write-Information',
        'Write-Output', 'Out-String', 'Out-Null', 'New-Object', 'Add-Type', 'Export-ModuleMember'
        $writingMethods = 'SetAccessControl', 'SetAccessRule', 'SetAccessRuleProtection', 'AddAccessRule',
        'RemoveAccessRule', 'RemoveAccessRuleAll', 'RemoveAccessRuleSpecific', 'PurgeAccessRules',
        'ResetAccessRule', 'ModifyAccessRule', 'SetOwner', 'SetGroup', 'SetSecurityDescriptorBinaryForm',
        'Delete', 'MoveTo', 'CopyTo', 'Create', 'CreateSubdirectory', 'SetValue', 'DeleteValue',
        'CreateSubKey', 'DeleteSubKey', 'DeleteSubKeyTree', 'WriteAllText', 'WriteAllBytes', 'AppendAllText',
        'Move'

        # Native Windows calls declared in C# (Add-Type) are checked by name: only these may appear.
        $allowedNativeCalls = @('LookupAccountSid')

        # LDAP: the module only sends searches. Requests are sent in one place only
        # (Search-LdapDirectory), and no request that changes the directory may appear anywhere,
        # written as a type or given to New-Object as text. ExtendedRequest is in the list because
        # it can change a password.
        $writingLdapRequests = 'AddRequest', 'ModifyRequest', 'DeleteRequest', 'ModifyDNRequest', 'ExtendedRequest'
        $ldapSender = 'Search-LdapDirectory.ps1'

        # The few calls above that are allowed, each in one file only and each exactly once, so an
        # exception cannot spread or linger after the code that needed it is gone:
        # - The one file the module writes is the report it is asked for (ADR 0007), in
        #   Export-WinOpsAuditReport: File.WriteAllText for a file of its own beside the report,
        #   File.Move to put it in place of the report, and File.Delete to clear it away when the
        #   move fails.
        # - A remote audit opens the CIM session it reads through, and closes it.
        # - The parallel engine (ADR 0008) makes the PowerShell instances of its runspaces, and
        #   makes the work again from its text inside each runspace.
        $allowed = @{
            'Export-WinOpsAuditReport.ps1' = '[System.IO.File]::WriteAllText', '[System.IO.File]::Move', '[System.IO.File]::Delete'
            'Get-RemoteInventory.ps1'      = 'New-CimSession', 'Remove-CimSession'
            'Get-ParallelResult.ps1'       = '[powershell]::Create', '[scriptblock]::Create'
        }
        $used = @{}
        $allow = {
            param([string] $file, [string] $call)
            if ($allowed.ContainsKey($file) -and $call -in $allowed[$file]) {
                $used[$file] = @($used[$file]) + $call | Where-Object { $_ }
                return $true
            }
            $false
        }

        $files = @(Get-ChildItem -Path (Join-Path $PSScriptRoot '../src') -Recurse -Include '*.ps1', '*.psm1')
        $files.Count | Should -BeGreaterThan 10 -Because 'the test must read the code of the module'
        $found = foreach ($file in $files) {
            $tree = [System.Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref] $null, [ref] $null)
            $nativeCalls = [regex]::Matches((Get-Content -LiteralPath $file.FullName -Raw), 'static\s+extern\s+\S+\s+(\w+)\s*\(')
            foreach ($call in $nativeCalls) {
                if ($call.Groups[1].Value -notin $allowedNativeCalls) {
                    "$($file.Name): native $($call.Groups[1].Value)"
                }
            }
            $commands = $tree.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] }, $true)
            foreach ($command in $commands) {
                $name = $command.GetCommandName()
                if ($name -and ($name -split '-')[0] -in $writingVerbs -and $name -notin $harmless -and
                    -not (& $allow $file.Name $name)) {
                    "$($file.Name): $name"
                }
                if ($name -eq 'New-Object') {
                    foreach ($element in $command.CommandElements | Select-Object -Skip 1) {
                        if ($element -is [System.Management.Automation.Language.StringConstantExpressionAst] -and
                            ($element.Value -split '\.')[-1] -in $writingLdapRequests) {
                            "$($file.Name): New-Object $($element.Value)"
                        }
                    }
                }
            }
            $calls = $tree.FindAll({ param($node) $node -is [System.Management.Automation.Language.InvokeMemberExpressionAst] }, $true)
            foreach ($call in $calls) {
                if ($call.Member -is [System.Management.Automation.Language.StringConstantExpressionAst] -and
                    $call.Member.Value -in $writingMethods -and
                    -not ($call.Static -and (& $allow $file.Name "$($call.Expression)::$($call.Member.Value)"))) {
                    "$($file.Name): .$($call.Member.Value)()"
                }
                if ($call.Member -is [System.Management.Automation.Language.StringConstantExpressionAst] -and
                    $call.Member.Value -in 'SendRequest', 'BeginSendRequest' -and $file.Name -ne $ldapSender) {
                    "$($file.Name): .$($call.Member.Value)() outside $ldapSender"
                }
            }
            $types = $tree.FindAll({ param($node) $node -is [System.Management.Automation.Language.TypeExpressionAst] -or
                    $node -is [System.Management.Automation.Language.TypeConstraintAst] }, $true)
            foreach ($type in $types) {
                $typeName = ($type.TypeName.FullName -split '\.')[-1]
                if ($typeName -in $writingLdapRequests) {
                    "$($file.Name): [$($type.TypeName.FullName)]"
                }
            }
        }
        $found | Should -BeNullOrEmpty -Because 'the module must not change anything'
        foreach ($file in $allowed.Keys) {
            @($used[$file] | Sort-Object) | Should -Be @($allowed[$file] | Sort-Object) -Because "$file may make these calls once each, and still needs them"
        }
    }

    It 'documents every exported cmdlet: synopsis, description, an example and each parameter' {
        foreach ($command in Get-Command -Module WinOpsAudit) {
            $help = Get-Help $command.Name -Full
            $help.Synopsis | Should -Not -BeNullOrEmpty -Because "$($command.Name) needs a synopsis"
            $help.Description.Text | Should -Not -BeNullOrEmpty -Because "$($command.Name) needs a description"
            @($help.Examples.Example).Count | Should -BeGreaterThan 0 -Because "$($command.Name) needs an example"
            $common = [System.Management.Automation.PSCmdlet]::CommonParameters
            foreach ($name in $command.Parameters.Keys | Where-Object { $_ -notin $common }) {
                $parameter = $help.Parameters.Parameter | Where-Object Name -EQ $name
                $parameter.Description.Text | Should -Not -BeNullOrEmpty -Because "-$name of $($command.Name) needs a description"
            }
        }
    }
}

Describe 'Get-WinOpsAuditRule (@cmdlet.rule)' {
    It 'returns rule objects, not text' {
        $rules = Get-WinOpsAuditRule
        $rules.Count | Should -BeGreaterThan 0
        $rules[0].PSObject.TypeNames | Should -Contain 'WinOpsAudit.Rule'
        $rules[0].PSObject.Properties.Name | Should -Be 'Id', 'Area', 'Title', 'Severity', 'Status', 'Session'
    }

    It 'gives every rule a unique id, a known area, a severity and a status' {
        $rules = Get-WinOpsAuditRule
        ($rules.Id | Sort-Object -Unique).Count | Should -Be $rules.Count
        $rules.Area | Should -BeIn 'Inventory', 'Certificates', 'FolderPermissions', 'ActiveDirectory'
        $rules.Severity | Should -BeIn 'Info', 'Low', 'Medium', 'High'
        $rules.Status | Should -BeIn 'Planned', 'Available'
    }

    It 'filters by area' {
        $rules = Get-WinOpsAuditRule -Area Certificates
        $rules.Count | Should -BeGreaterThan 0
        $rules.Area | Should -Be (@('Certificates') * $rules.Count)
    }

    It 'filters by id with wildcards, and takes ids from the pipeline' {
        (Get-WinOpsAuditRule -Id 'AD-*').Id | Should -Be 'AD-001', 'AD-002', 'AD-003', 'AD-004'
        (Get-WinOpsAuditRule -Id 'CRT-00?').Id | Should -Be 'CRT-001', 'CRT-002', 'CRT-003'
        ('CRT-001', 'ACL-002' | Get-WinOpsAuditRule).Id | Should -Be 'CRT-001', 'ACL-002'
    }

    It 'returns each rule once, even when the ids overlap or repeat' {
        (Get-WinOpsAuditRule -Id 'AD-*', 'AD-001').Id | Should -Be 'AD-001', 'AD-002', 'AD-003', 'AD-004'
        ('CRT-001', 'crt-001' | Get-WinOpsAuditRule).Id | Should -Be 'CRT-001'
    }

    It 'combines -Id and -Area, and an id left out by -Area is not an error' {
        $rules = Get-WinOpsAuditRule -Id 'CRT-001', 'INV-001' -Area Inventory -ErrorVariable problems -ErrorAction SilentlyContinue
        $rules.Id | Should -Be 'INV-001'
        $problems.Count | Should -Be 0
    }

    It 'writes an error for an exact id that does not exist, and goes on with the rest' {
        $rules = Get-WinOpsAuditRule -Id 'NOPE-1', 'CRT-001' -ErrorVariable problems -ErrorAction SilentlyContinue
        $rules.Id | Should -Be 'CRT-001'
        $problems.Count | Should -Be 1
        $problems[0].CategoryInfo.Category | Should -Be 'ObjectNotFound'
    }

    It 'writes no error when a wildcard matches nothing' {
        Get-WinOpsAuditRule -Id 'NOPE-*' -ErrorVariable problems -ErrorAction SilentlyContinue | Should -BeNullOrEmpty
        $problems.Count | Should -Be 0
    }

    It 'agrees with the other places that list the areas and the rules' {
        $command = Get-Command Get-WinOpsAuditRule
        $validAreas = $command.Parameters['Area'].Attributes |
            Where-Object { $_ -is [System.Management.Automation.ValidateSetAttribute] } |
            ForEach-Object ValidValues
        $rules = Get-WinOpsAuditRule
        ($rules.Area | Sort-Object -Unique) | Should -Be ($validAreas | Sort-Object)
        # progress.yml lists the same rules, for roadmap-badges, with the ids in lowercase.
        $catalog = Get-Content (Join-Path $PSScriptRoot '../progress.yml') -Raw
        $catalogIds = [regex]::Matches($catalog, '\{ id: ([a-z]+-\d{3}),') | ForEach-Object { $_.Groups[1].Value.ToUpperInvariant() }
        ($catalogIds | Sort-Object) | Should -Be ($rules.Id | Sort-Object)
    }

    It 'rejects an unknown area before doing anything' {
        { Get-WinOpsAuditRule -Area 'Printers' } | Should -Throw -ErrorId 'ParameterArgumentValidationError,Get-WinOpsAuditRule'
    }
}
