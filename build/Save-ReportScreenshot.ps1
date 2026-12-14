<#
.SYNOPSIS
Saves a picture of an HTML report as Chrome shows it, in the light or the dark colour scheme.

.DESCRIPTION
CI uses it for the pictures in the README: it audits the test lab, writes the reports, takes
their pictures and publishes them on GitHub Pages with the progress badges, so they always show
what the current code writes.

Chrome runs with no window and its own empty profile, which is deleted afterwards. The report is
a local file that loads nothing from elsewhere (its Content-Security-Policy forbids it). Chrome
still makes requests of its own in the background, even with the switches that turn most of
them off, so it is also told that no host name exists: nothing it asks for can be reached. Chrome's sandbox is turned off as well, because
Ubuntu 24.04 and later refuse it to programs outside their own packages; that is safe only for a
file like this, which the module wrote itself.

.PARAMETER Path
The HTML report.

.PARAMETER Destination
The PNG file to write. Its folder must exist.

.PARAMETER ColorScheme
Light or Dark: the colour scheme the page is told the system uses. The report follows it.

.PARAMETER Width
The width of the page, in CSS pixels. 1024 by default: a README column is 830 to 1012 pixels
wide, so the report's text keeps close to its own size there.

.PARAMETER Height
The height of the picture, in CSS pixels. Chrome takes what fits in the window, so give the height
of the report's content to show all of it.

.PARAMETER Scale
Device pixels per CSS pixel. 2 by default, so the text stays sharp on high-density screens: a page
1024 wide makes a picture 2048 pixels wide.

.PARAMETER Chrome
Chrome or Chromium. By default, $env:CHROME_BIN (set on the GitHub runners), then google-chrome
or chromium on the PATH.

.EXAMPLE
./build/Save-ReportScreenshot.ps1 -Path out/reports/accounts.html -Destination out/accounts-dark.png -ColorScheme Dark
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string] $Path,

    [Parameter(Mandatory)]
    [string] $Destination,

    [ValidateSet('Light', 'Dark')]
    [string] $ColorScheme = 'Light',

    [ValidateRange(320, 3840)]
    [int] $Width = 1024,

    [ValidateRange(240, 4320)]
    [int] $Height = 800,

    [ValidateRange(1, 3)]
    [double] $Scale = 2,

    [string] $Chrome
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

if (-not $Chrome) {
    $Chrome = if ($env:CHROME_BIN) {
        $env:CHROME_BIN
    } else {
        Get-Command -Name google-chrome, chromium -CommandType Application -ErrorAction SilentlyContinue |
            Select-Object -First 1 -ExpandProperty Source
    }
}
if (-not $Chrome) {
    throw 'Chrome was not found. Give its path with -Chrome or in $env:CHROME_BIN.'
}

$page = [System.Uri]::new((Resolve-Path -LiteralPath $Path).ProviderPath).AbsoluteUri
$picture = Join-Path (Resolve-Path -LiteralPath (Split-Path -Parent ([System.IO.Path]::GetFullPath($Destination)))).ProviderPath (Split-Path -Leaf $Destination)
$profileFolder = Join-Path ([System.IO.Path]::GetTempPath()) "winopsaudit-chrome-$([guid]::NewGuid())"

# preferredColorScheme is Blink's own setting: 0 is dark, 1 is light. It sets what the page reads
# in prefers-color-scheme, whatever the system's theme.
$scheme = if ($ColorScheme -eq 'Dark') { 0 } else { 1 }
$arguments = @(
    '--headless'
    '--no-sandbox'
    "--user-data-dir=$profileFolder"
    '--disable-background-networking'
    '--disable-component-update'
    '--no-first-run'
    '--no-default-browser-check'
    '--host-resolver-rules=MAP * ~NOTFOUND'
    '--disable-gpu'
    '--hide-scrollbars'
    "--force-device-scale-factor=$($Scale.ToString([cultureinfo]::InvariantCulture))"
    "--blink-settings=preferredColorScheme=$scheme"
    "--window-size=$Width,$Height"
    "--screenshot=$picture"
    $page
)

try {
    if (Test-Path -LiteralPath $picture) {
        Remove-Item -LiteralPath $picture
    }
    $output = & $Chrome @arguments 2>&1
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $picture)) {
        throw "Chrome could not take the picture of $Path (exit code $LASTEXITCODE): $($output -join ' ')"
    }
} finally {
    Remove-Item -LiteralPath $profileFolder -Recurse -Force -ErrorAction SilentlyContinue
}
Get-Item -LiteralPath $picture
