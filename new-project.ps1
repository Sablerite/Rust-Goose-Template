<#
.SYNOPSIS
Creates a new Rust + Goose project from this template.

.DESCRIPTION
Copies the template folder to a new folder named after the project and
replaces the placeholder name everywhere, in file contents and in file and
folder names. Then it pins the installed Rust and Goose versions, starts a
git repository with a first commit, and checks that every tool is present.

Works in PowerShell 7 and Windows PowerShell 5.1.

.PARAMETER Name
The project name: lowercase letters, digits and single hyphens, starting
with a letter (for example my-app). It becomes the folder name, the crate
names (my-app, my-app-core) and the prefix of the Goose exports (my_app_).

.PARAMETER Path
The folder to create the project in. Default: the current folder.

.PARAMETER NoGit
Skip `git init` and the first commit.

.PARAMETER SkipDoctor
Skip the tool check at the end.

.EXAMPLE
rgnew my-app

.EXAMPLE
rgnew my-app -Path D:\code
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true, Position = 0)]
    [string]$Name,
    [string]$Path = (Get-Location).Path,
    [switch]$NoGit,
    [switch]$SkipDoctor
)

$ErrorActionPreference = 'Stop'
$templateDir = Join-Path $PSScriptRoot 'template'

function Stop-WithError([string]$Message) {
    Write-Host "error: $Message" -ForegroundColor Red
    exit 1
}

# --- The name ---------------------------------------------------------------

# The name rules ship with every project (for `just rename-app`), so the
# generator loads the same file instead of keeping its own copy.
$nameRules = Join-Path $templateDir 'scripts\project-name.ps1'
if (-not (Test-Path $nameRules)) {
    Stop-WithError ("the name rules are missing: {0}" -f $nameRules)
}
. $nameRules
$nameProblem = Test-ProjectName $Name
if ($nameProblem) { Stop-WithError $nameProblem }
$snake = ConvertTo-SnakeName $Name
$title = ConvertTo-TitleName $Name

# --- The destination --------------------------------------------------------

if (-not (Test-Path $templateDir)) {
    Stop-WithError ("the template folder is missing: {0}" -f $templateDir)
}
if (-not (Test-Path $Path -PathType Container)) {
    Stop-WithError ("the folder '{0}' does not exist." -f $Path)
}
$dest = Join-Path (Resolve-Path $Path).Path $Name
if (Test-Path $dest) {
    Stop-WithError ("'{0}' already exists. Pick another name or folder." -f $dest)
}

# --- Copy with the name replaced --------------------------------------------

# Build output and hidden folders (git, editor and tool state) are not copied,
# except the two hidden folders that belong to every project.
$keepHidden = @('.cargo', '.vscode')
$utf8NoBom = New-Object System.Text.UTF8Encoding $false

function Get-NewName([string]$Text) {
    return $Text.Replace('rgt-app', $Name).Replace('rgt_app', $snake)
}

function Get-NewText([string]$Text) {
    return $Text.Replace('Rgt App', $title).Replace('rgt-app', $Name).Replace('rgt_app', $snake)
}

$templateFull = (Resolve-Path $templateDir).Path.TrimEnd('\', '/')
$files = Get-ChildItem -Path $templateFull -Recurse -File -Force | Where-Object {
    $relative = $_.FullName.Substring($templateFull.Length + 1)
    $folders = @($relative -split '[\\/]' | Select-Object -SkipLast 1)
    -not ($folders | Where-Object { $_ -eq 'target' -or ($_.StartsWith('.') -and $keepHidden -notcontains $_) })
}

New-Item -ItemType Directory -Path $dest | Out-Null
foreach ($file in $files) {
    $relative = $file.FullName.Substring($templateFull.Length + 1)
    $target = Join-Path $dest (Get-NewName $relative)
    $targetDir = Split-Path -Parent $target
    if (-not (Test-Path $targetDir)) { New-Item -ItemType Directory -Path $targetDir -Force | Out-Null }
    if (Test-ProjectTextFile $file) {
        $content = [System.IO.File]::ReadAllText($file.FullName, [System.Text.Encoding]::UTF8)
        [System.IO.File]::WriteAllText($target, (Get-NewText $content), $utf8NoBom)
    } else {
        Copy-Item -LiteralPath $file.FullName -Destination $target
    }
}

# --- Pin the installed toolchains -------------------------------------------

$rustVersion = $null
foreach ($probe in @(@('rustup', 'run', 'stable', 'rustc', '--version'), @('rustc', '--version'))) {
    try {
        $out = & $probe[0] $probe[1..($probe.Length - 1)] 2>$null | Select-Object -First 1
        if ($out -match 'rustc (\d+)\.(\d+)\.(\d+)') { $rustVersion = $matches; break }
    } catch { }
}
$templateRust = [regex]::Match([System.IO.File]::ReadAllText((Join-Path $dest 'rust-toolchain.toml')), 'channel = "([^"]*)"').Groups[1].Value
if ($rustVersion -and [version]($rustVersion[0] -replace '^rustc ') -lt [version]$templateRust) {
    Write-Host ('note: the installed {0} is older than the {1} this project needs; rustup downloads {1} on the first build.' -f $rustVersion[0], $templateRust) -ForegroundColor Yellow
} elseif ($rustVersion) {
    $full = '{0}.{1}.{2}' -f $rustVersion[1], $rustVersion[2], $rustVersion[3]
    $minor = '{0}.{1}' -f $rustVersion[1], $rustVersion[2]
    $toolchainFile = Join-Path $dest 'rust-toolchain.toml'
    $text = [System.IO.File]::ReadAllText($toolchainFile) -replace 'channel = "[^"]*"', ('channel = "{0}"' -f $full)
    [System.IO.File]::WriteAllText($toolchainFile, $text, $utf8NoBom)
    $cargoFile = Join-Path $dest 'Cargo.toml'
    $text = [System.IO.File]::ReadAllText($cargoFile) -replace 'rust-version = "[^"]*"', ('rust-version = "{0}"' -f $minor)
    [System.IO.File]::WriteAllText($cargoFile, $text, $utf8NoBom)
} else {
    Write-Host 'warning: Rust was not found, so rust-toolchain.toml keeps the template''s version.' -ForegroundColor Yellow
}

$goose = Get-Command goose -ErrorAction SilentlyContinue
if ($goose) {
    $gooseVersion = (& $goose.Source version | Select-Object -First 1).Trim()
    $gooseFile = Join-Path $dest '.goose-version'
    $templateGoose = [System.IO.File]::ReadAllText($gooseFile).Trim()
    if ((ConvertTo-GooseVersion $gooseVersion) -lt (ConvertTo-GooseVersion $templateGoose)) {
        Write-Host ('warning: {0} is installed, but this project needs {1} or newer. Update Goose before building.' -f $gooseVersion, $templateGoose) -ForegroundColor Yellow
    } else {
        [System.IO.File]::WriteAllText($gooseFile, "$gooseVersion`n", $utf8NoBom)
    }
} else {
    Write-Host 'warning: goose was not found, so .goose-version keeps the template''s version.' -ForegroundColor Yellow
}

# --- A clean slate ----------------------------------------------------------

# The new project is a product, not a copy of the template's development.
# The template's own history is never copied: it lives outside template/,
# and hidden folders inside it are skipped. Here the few lines of the manual that mention the template
# are removed, so nothing in the project says where it came from.
$manual = Join-Path $dest 'docs\MANUAL.md'
if (Test-Path $manual) {
    $text = [System.IO.File]::ReadAllText($manual)
    $text = [regex]::Replace($text, '(?s)\n### Starting another project\n.*?(?=\n---\n)', '')
    $text = $text.Replace(' (the template installer sets this up)', '')
    [System.IO.File]::WriteAllText($manual, $text, $utf8NoBom)
}

# --- Format -----------------------------------------------------------------

# The new name changes line lengths, so let rustfmt re-wrap the Rust code;
# otherwise a long name would fail the project's own format check.
# (Goose's formatter never moves line breaks, so the Goose code needs nothing.)
if (Get-Command cargo -ErrorAction SilentlyContinue) {
    Push-Location $dest
    try {
        cargo fmt --all
        if ($LASTEXITCODE) { Write-Host 'warning: cargo fmt failed; run `just fmt` in the project.' -ForegroundColor Yellow }
        # Put the new crate names in Cargo.lock now, so the first build leaves git clean.
        cargo update --workspace --quiet
        if ($LASTEXITCODE) { Write-Host 'warning: Cargo.lock could not be updated; the first build does it.' -ForegroundColor Yellow }
    } finally {
        Pop-Location
    }
}

# --- Git --------------------------------------------------------------------

if (-not $NoGit) {
    if (Get-Command git -ErrorAction SilentlyContinue) {
        git -C $dest init -q -b main
        $userName = git -C $dest config user.name
        $userEmail = git -C $dest config user.email
        if ($userName -and $userEmail) {
            git -C $dest add -A
            git -C $dest commit -q -m 'Initial commit'
            if ($LASTEXITCODE) { Write-Host 'warning: the first commit failed (see above); commit the project yourself.' -ForegroundColor Yellow }
        } else {
            Write-Host 'note: git has no user name or email set, so there is no first commit yet.' -ForegroundColor Yellow
        }
    } else {
        Write-Host 'note: git was not found, so the project is not a git repository.' -ForegroundColor Yellow
    }
}

# --- Done -------------------------------------------------------------------

Write-Host ''
Write-Host ("Created {0} in {1}" -f $title, $dest) -ForegroundColor Green
if (-not $SkipDoctor) {
    Write-Host ''
    & (Join-Path $dest 'scripts\doctor.ps1')
}
Write-Host ''
Write-Host 'Next:'
Write-Host ('  cd "{0}"' -f $dest)
Write-Host '  just build      # the first build takes a minute or two'
Write-Host '  just run'
Write-Host '  just            # every command'
Write-Host '  The manual is in docs\MANUAL.md'
exit 0
