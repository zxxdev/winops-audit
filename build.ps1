<#
.SYNOPSIS
Builds and checks WinOpsAudit: the same steps locally and in CI.

.DESCRIPTION
Tasks, run in the order given:
  Bootstrap  Installs the tools pinned in build/requirements.psd1 (current user only).
  Lint       PSScriptAnalyzer over the module, the tests, build/ and this script. Any finding fails.
  LabUp      Builds and starts the test lab (lab/): a Samba domain controller in a Docker
             container, made new every time. Needs Docker with Linux containers.
  LabDown    Stops and removes the test lab.
  Test       Pester, with test results (JUnit) and code coverage (JaCoCo) in ./out.
             Fails below the coverage target. The tests tagged Lab need the test lab running;
             -NoLab leaves them out.
  Help       Writes the command reference in docs/commands from the comment-based help.
  HelpCheck  Like Help, then fails if docs/commands differs from what is committed.
  All        Bootstrap, Lint, LabUp, Test and HelpCheck (without LabUp with -NoLab).

.PARAMETER NoLab
Leaves out the tests tagged Lab, and LabUp from All. For a computer without Linux containers,
such as the Windows runners of GitHub.

.EXAMPLE
./build.ps1 -Task Lint, Test

.EXAMPLE
./build.ps1 -Task Test -NoLab
#>
[CmdletBinding()]
param(
    [ValidateSet('Bootstrap', 'Lint', 'LabUp', 'LabDown', 'Test', 'Help', 'HelpCheck', 'All')]
    [string[]] $Task = 'All',

    [switch] $NoLab
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$root = $PSScriptRoot
$manifest = Join-Path $root 'src/WinOpsAudit/WinOpsAudit.psd1'
$out = Join-Path $root 'out'
$coverageTarget = 80

# The test lab: one container, reachable only from this computer (127.0.0.1). The ports are high
# ones, so they do not clash with a directory already running here.
$labImage = 'winopsaudit-lab:local'
$labContainer = 'winopsaudit-lab'
$labLdapsPort = 6636
$labLdapPort = 6389
$labTimeoutSeconds = 180

function Import-Tool {
    param([Parameter(Mandatory)] [string] $Name)
    $version = (Import-PowerShellDataFile (Join-Path $root 'build/requirements.psd1'))[$Name]
    Import-Module -Name $Name -RequiredVersion $version -Force
}

function Invoke-Bootstrap {
    $requirements = Import-PowerShellDataFile (Join-Path $root 'build/requirements.psd1')
    foreach ($name in $requirements.Keys | Sort-Object) {
        $version = $requirements[$name]
        if (Get-Module -ListAvailable -Name $name | Where-Object Version -EQ $version) {
            Write-Information "$name $version is already installed." -InformationAction Continue
            continue
        }
        Write-Information "Installing $name $version from the PowerShell Gallery." -InformationAction Continue
        Install-PSResource -Name $name -Version $version -Repository PSGallery -Scope CurrentUser -TrustRepository -Quiet
    }
}

function Invoke-Lint {
    Import-Tool PSScriptAnalyzer
    $settings = Join-Path $root 'PSScriptAnalyzerSettings.psd1'
    $paths = (Join-Path $root 'src'), (Join-Path $root 'tests'), (Join-Path $root 'build'), (Join-Path $root 'build.ps1')
    $findings = $paths | ForEach-Object { Invoke-ScriptAnalyzer -Path $_ -Recurse -Settings $settings }
    if ($findings) {
        $table = $findings | Format-Table -AutoSize RuleName, Severity, ScriptName, Line, Message | Out-String
        Write-Information $table -InformationAction Continue
        throw "PSScriptAnalyzer found $(@($findings).Count) problem(s)."
    }
    Write-Information 'PSScriptAnalyzer: no findings.' -InformationAction Continue
}

function Invoke-Docker {
    # Runs docker with the arguments given and stops the build if it fails.
    param([Parameter(Mandatory)] [string[]] $Arguments)
    & docker @Arguments
    if ($LASTEXITCODE -ne 0) {
        throw "docker $($Arguments[0]) failed with exit code $LASTEXITCODE."
    }
}

function Invoke-LabUp {
    if (-not (Get-Command -Name docker -CommandType Application -ErrorAction Ignore)) {
        throw 'The test lab needs Docker, with Linux containers. Without it, run the tests with -NoLab.'
    }
    $clock = [System.Diagnostics.Stopwatch]::StartNew()
    Invoke-Docker -Arguments @('build', '--quiet', '--tag', $labImage, (Join-Path $root 'lab')) | Out-Null

    # Always a new container, never the one from before: whatever an earlier run left is gone.
    Invoke-LabDown
    Invoke-Docker -Arguments @(
        'run', '--detach', '--name', $labContainer, '--hostname', 'dc1',
        '--publish', "127.0.0.1:${labLdapsPort}:636", '--publish', "127.0.0.1:${labLdapPort}:389",
        '--security-opt', 'no-new-privileges', $labImage) | Out-Null

    # The container leaves /export/ready when LDAPS answers (lab/start.sh). A container that
    # stops, or takes too long, fails the build with its log.
    while ($true) {
        docker exec $labContainer test -f /export/ready 2>$null
        if ($LASTEXITCODE -eq 0) {
            break
        }
        $running = docker inspect --format '{{.State.Running}}' $labContainer 2>$null
        if ($running -ne 'true' -or $clock.Elapsed.TotalSeconds -gt $labTimeoutSeconds) {
            docker logs --tail 60 $labContainer 2>&1 | Write-Output
            throw "The test lab did not start within $labTimeoutSeconds seconds (its log is above)."
        }
        Start-Sleep -Seconds 1
    }

    # What the tests need: the lab CA and the reader account, plus where to connect. out/ is
    # ignored by Git, and the password is new on every start.
    $lab = Join-Path $out 'lab'
    Remove-Item -LiteralPath $lab -Recurse -Force -ErrorAction Ignore
    New-Item -ItemType Directory -Path $lab -Force | Out-Null
    Invoke-Docker -Arguments @('cp', "${labContainer}:/export/.", $lab)
    $file = Join-Path $lab 'lab.json'
    $info = Get-Content -LiteralPath $file -Raw | ConvertFrom-Json -AsHashtable
    # 127.0.0.1 and not localhost: the LDAP library of Linux swaps "localhost" for the name of the
    # computer before it checks the certificate, and that name is not in it.
    $info.server = '127.0.0.1'
    $info.ldapsPort = $labLdapsPort
    $info.ldapPort = $labLdapPort
    $info | ConvertTo-Json | Set-Content -LiteralPath $file
    $message = 'Test lab ready in {0:N0} s: LDAPS on 127.0.0.1:{1}, run {2}.' -f $clock.Elapsed.TotalSeconds, $labLdapsPort, $info.runId
    Write-Information $message -InformationAction Continue
}

function Invoke-LabDown {
    # Nothing to remove is fine: docker rm fails then, and that is ignored.
    docker rm --force $labContainer 2>$null | Out-Null
}

function Invoke-Test {
    Import-Tool Pester
    New-Item -ItemType Directory -Path $out -Force | Out-Null
    $config = New-PesterConfiguration
    $config.Run.Path = Join-Path $root 'tests'
    $config.Run.Throw = $true
    $config.Run.PassThru = $true
    if ($NoLab) {
        $config.Filter.ExcludeTag = 'Lab'
    }
    $config.Output.Verbosity = 'Detailed'
    $config.TestResult.Enabled = $true
    $config.TestResult.OutputFormat = 'JUnitXml'
    $config.TestResult.OutputPath = Join-Path $out 'test-results.xml'
    $config.CodeCoverage.Enabled = $true
    $config.CodeCoverage.Path = Join-Path $root 'src'
    $config.CodeCoverage.OutputFormat = 'JaCoCo'
    $config.CodeCoverage.OutputPath = Join-Path $out 'coverage.xml'
    $config.CodeCoverage.CoveragePercentTarget = $coverageTarget
    $result = Invoke-Pester -Configuration $config
    $coverage = [math]::Round($result.CodeCoverage.CoveragePercent, 1)
    if ($coverage -lt $coverageTarget) {
        throw "Code coverage is $coverage%, below the $coverageTarget% target."
    }
}

function Invoke-Help {
    # PlatyPS reads optional help properties that may not exist, which strict mode turns into
    # errors. Strict mode stays on everywhere else; this only affects this function's scope.
    Set-StrictMode -Off
    Import-Tool Microsoft.PowerShell.PlatyPS
    Import-Module $manifest -Force

    # The Markdown pages are the source of the help: one per cmdlet (Verb-Noun.md), written by
    # hand. They are not rewritten here: Update-MarkdownCommandHelp changes the date and the
    # blank lines on every run. The Pester tests check that every parameter of the code has
    # its description in the built help, so a page that falls behind the code fails CI.
    $pages = @(Get-ChildItem -Path (Join-Path $root 'docs/commands/WinOpsAudit') -Filter '*-*.md')

    # New-MarkdownCommandHelp leaves placeholders for what it cannot know: none may remain.
    $placeholders = $pages | Select-String -Pattern '{{' -SimpleMatch
    if ($placeholders) {
        $placeholders | ForEach-Object { Write-Information "$($_.Filename):$($_.LineNumber): $($_.Line.Trim())" -InformationAction Continue }
        throw 'The help has placeholders to fill in (above).'
    }

    # Build the help file Get-Help reads (MAML) into the module.
    $help = $pages | ForEach-Object { Import-MarkdownCommandHelp -Path $_.FullName }
    $staging = Join-Path $out 'help'
    Remove-Item -Path $staging -Recurse -Force -ErrorAction Ignore
    Export-MamlCommandHelp -CommandHelp $help -OutputFolder $staging -Force | Out-Null
    $maml = Get-ChildItem -Path $staging -Recurse -Filter '*.xml' | Select-Object -First 1
    $target = Join-Path $root 'src/WinOpsAudit/en-US'
    New-Item -ItemType Directory -Path $target -Force | Out-Null
    Copy-Item -LiteralPath $maml.FullName -Destination (Join-Path $target 'WinOpsAudit-help.xml') -Force
    Write-Information 'Help built into src/WinOpsAudit/en-US/WinOpsAudit-help.xml.' -InformationAction Continue
}

function Invoke-HelpCheck {
    Invoke-Help
    $paths = 'docs/commands', 'src/WinOpsAudit/en-US'
    # New, untracked files must count as differences too.
    git -C $root add --intent-to-add -- $paths
    if ($LASTEXITCODE -ne 0) {
        throw 'git add failed: cannot check the help.'
    }
    git -C $root diff --exit-code --stat -- $paths
    if ($LASTEXITCODE -ne 0) {
        throw 'The help is out of date: run ./build.ps1 -Task Help and commit the result.'
    }
}

$steps = if ($Task -notcontains 'All') {
    $Task
} elseif ($NoLab) {
    'Bootstrap', 'Lint', 'Test', 'HelpCheck'
} else {
    'Bootstrap', 'Lint', 'LabUp', 'Test', 'HelpCheck'
}
foreach ($step in $steps) {
    Write-Information "== $step" -InformationAction Continue
    & "Invoke-$step"
}
