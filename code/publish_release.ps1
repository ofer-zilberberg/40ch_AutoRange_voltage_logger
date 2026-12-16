<#
  publish_release.ps1
  Commits the Processing project, pushes it to GitHub and publishes a Release
  with the Inno Setup installer attached.

  Requirements (one time):
    - Git for Windows
    - GitHub CLI:  winget install GitHub.cli     then:  gh auth login

  Usage (PowerShell):
    powershell -ExecutionPolicy Bypass -File .\publish_release.ps1 -Version 1.2
    powershell -ExecutionPolicy Bypass -File .\publish_release.ps1 -Version 1.2 -SkipRelease
#>
param(
    [string]$Version    = "1.2",
    [string]$ProjectDir = "D:\Users\ofer_\Documents\Processing\ADC_USB_MULTI",
    [string]$RepoName   = "40ch_AutoRange_voltage_logger",
    [string]$Message    = "",
    [switch]$SkipRelease
)

$ErrorActionPreference = "Stop"

function Fail($text) { Write-Host "ERROR: $text" -ForegroundColor Red; exit 1 }
function Step($text) { Write-Host "`n== $text" -ForegroundColor Cyan }

# ---------------------------------------------------------------- checks
Step "Checking tools"
if (-not (Get-Command git -ErrorAction SilentlyContinue)) { Fail "Git is not installed (https://git-scm.com/downloads/win)." }
$haveGh = [bool](Get-Command gh -ErrorAction SilentlyContinue)
if (-not $haveGh) {
    if ($SkipRelease) { Write-Host "GitHub CLI not found (not needed with -SkipRelease, but needed to create a new repo)." }
    else { Fail "GitHub CLI is not installed. Run: winget install GitHub.cli   then: gh auth login" }
}
if ($haveGh) {
    $ErrorActionPreference = "Continue"
    gh auth status 2>&1 | Out-Null
    $loggedIn = ($LASTEXITCODE -eq 0)
    $ErrorActionPreference = "Stop"
    if (-not $loggedIn) { Fail "Not logged in to GitHub. Run: gh auth login" }
}

if (-not (Test-Path $ProjectDir)) { Fail "Project folder not found: $ProjectDir" }
Set-Location $ProjectDir

$installer = Join-Path $ProjectDir "installer\ADC_40ch_USB_Logger_Setup_$Version.exe"
if (-not $SkipRelease -and -not (Test-Path $installer)) { Fail "Installer not found: $installer" }

# ---------------------------------------------------------------- repo
Step "Preparing repository"
if (-not (Test-Path (Join-Path $ProjectDir ".git"))) {
    git init
    git branch -M main
}

# ---------------------------------------------------------------- .gitignore
$ignoreFile = Join-Path $ProjectDir ".gitignore"
$wanted = @(
    "windows-amd64/", "windows-arm64/", "windows-i586/", "linux-*/", "macos-*/",
    "installer/", "logs/", "setups/", "files.txt"
)
$existing = @()
if (Test-Path $ignoreFile) { $existing = Get-Content $ignoreFile }
$missing = $wanted | Where-Object { $existing -notcontains $_ }
if ($missing) {
    Write-Host "Adding to .gitignore: $($missing -join ', ')"
    Add-Content -Path $ignoreFile -Value $missing
}

# Stop tracking anything that is now ignored (e.g. committed earlier by mistake)
git rm -r --cached --ignore-unmatch --quiet windows-amd64 windows-arm64 installer logs setups files.txt 2>$null

# ---------------------------------------------------------------- commit
Step "Committing"
git add -A

# Safety: refuse files near GitHub's 100 MB limit
$tooBig = git diff --cached --name-only | Where-Object {
    (Test-Path $_) -and ((Get-Item $_).Length -gt 95MB)
}
if ($tooBig) {
    git reset --quiet
    Fail "These files are too large for GitHub (100 MB limit):`n$($tooBig -join "`n")`nAdd them to .gitignore and run again."
}

git status --short
$pending = git diff --cached --name-only
if ($pending) {
    if ([string]::IsNullOrWhiteSpace($Message)) { $Message = "Version ${Version} - updated sketch, user manual and docs" }
    git commit -m $Message
    if ($LASTEXITCODE -ne 0) { Fail "git commit failed." }
} else {
    Write-Host "Nothing new to commit."
}

# ---------------------------------------------------------------- push
Step "Pushing to GitHub"
$branch = git branch --show-current
$hasRemote = git remote 2>$null | Where-Object { $_ -eq "origin" }
if (-not $hasRemote) {
    if (-not $haveGh) { Fail "No 'origin' remote. Install GitHub CLI or add one: git remote add origin https://github.com/YOU/$RepoName.git" }
    Write-Host "No remote yet - creating public GitHub repository '$RepoName'..."
    gh repo create $RepoName --public --source . --remote origin --push
    if ($LASTEXITCODE -ne 0) { Fail "Could not create the repository." }
} else {
    git push -u origin $branch
    if ($LASTEXITCODE -ne 0) { Fail "git push failed (see message above)." }
}

# ---------------------------------------------------------------- release
if ($SkipRelease) { Write-Host "`nDone (release skipped)." -ForegroundColor Green; exit 0 }

Step "Publishing release v$Version"
$tag = "v$Version"

$notes = "Voltage Logger 40ch $Version.`n`nDownload and run the installer below. The Java runtime is included."
$sig = Get-AuthenticodeSignature $installer
if ($sig.Status -ne "Valid") {
    $notes += "`n`nNote: this installer is not code-signed, so Windows SmartScreen may show a warning. Choose 'More info' > 'Run anyway'."
}

$ErrorActionPreference = "Continue"   # gh prints "release not found" to stderr; that is not an error here
gh release view $tag 2>&1 | Out-Null
$releaseExists = ($LASTEXITCODE -eq 0)
$ErrorActionPreference = "Stop"
if ($releaseExists) {
    Write-Host "Release $tag already exists - replacing the installer file."
    gh release upload $tag $installer --clobber
} else {
    gh release create $tag $installer --title "Voltage Logger 40ch $Version" --notes $notes
}
if ($LASTEXITCODE -ne 0) { Fail "Release step failed." }

Write-Host "`nDone." -ForegroundColor Green
$ErrorActionPreference = "Continue"
gh release view $tag --web 2>&1 | Out-Null
