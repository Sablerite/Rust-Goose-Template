<#
.SYNOPSIS
Creates a Rust project, or adds an add-on to the project in this folder.

.EXAMPLE
rgnew my-app
.EXAMPLE
rgnew my-game game goose
.EXAMPLE
rgnew -Add goose
#>
param([switch]$Add, [Parameter(ValueFromRemainingArguments = $true)][string[]]$Words)

$ErrorActionPreference = 'Stop'
$addonsDir = Join-Path $PSScriptRoot 'addons'
$known = @(Get-ChildItem $addonsDir -Directory | ForEach-Object { $_.Name })
$utf8 = New-Object System.Text.UTF8Encoding $false
$untouched = "fn main() {`n    println!(`"Hello, world!`");`n}"

function Stop-WithError([string]$Message) {
    Write-Host "error: $Message" -ForegroundColor Red
    exit 1
}

function Read-Text([string]$File) { [System.IO.File]::ReadAllText($File).Replace("`r`n", "`n") }
function Write-Text([string]$File, [string]$Text) { [System.IO.File]::WriteAllText($File, $Text, $utf8) }

# An add-on is a folder of files to copy. Two of them are instructions instead:
# dependencies.txt (one `cargo add` per line) and Cargo.toml (added to the
# project's). If there is an after.ps1, it runs in the project at the end.
function Add-Addon([string]$Project, [string]$Addon) {
    $source = Join-Path $addonsDir $Addon
    $manifest = Join-Path $Project 'Cargo.toml'
    $lock = Join-Path $Project 'Cargo.lock'
    $name = [regex]::Match((Read-Text $manifest), '(?m)^name\s*=\s*"([^"]+)"').Groups[1].Value
    if (-not $name) { Stop-WithError 'Cargo.toml has no package name.' }

    $copies = @()
    foreach ($file in Get-ChildItem $source -Recurse -File -Force) {
        $relative = $file.FullName.Substring($source.Length + 1)
        if ($relative -in 'dependencies.txt', 'Cargo.toml', 'after.ps1') { continue }
        $target = Join-Path $Project $relative
        if ($relative -ne '.gitignore' -and (Test-Path $target)) {
            if ($relative -ne 'src\main.rs') { Stop-WithError "$relative already exists, so $Addon was not added." }
            if ((Read-Text $target).Trim() -ne $untouched) {
                $target = Join-Path $Project "src\main.$Addon.rs"
                Write-Host "note: src\main.rs has your code, so the $Addon version is in src\main.$Addon.rs. Merge the two." -ForegroundColor Yellow
            }
        }
        $copies += @{ From = $file; To = $target }
    }

    $old = @{}
    foreach ($file in @($copies | ForEach-Object { $_.To }) + $manifest, $lock) {
        $old[$file] = if (Test-Path $file) { [System.IO.File]::ReadAllBytes($file) }
    }
    foreach ($copy in $copies) {
        New-Item -ItemType Directory -Force (Split-Path $copy.To) | Out-Null
        if ($copy.From.Name -eq '.gitignore' -and (Test-Path $copy.To)) {
            Write-Text $copy.To ((Read-Text $copy.To).TrimEnd() + "`n" + (Read-Text $copy.From.FullName))
        } elseif ($copy.From.Extension -in '.jar', '.png') {
            Copy-Item $copy.From.FullName $copy.To
        } else {
            $text = (Read-Text $copy.From.FullName).Replace('rgt-app', $name).Replace('rgt_app', $name.Replace('-', '_'))
            Write-Text $copy.To $text
        }
    }

    Push-Location $Project
    try {
        $ok = $true
        $lines = Join-Path $source 'dependencies.txt'
        if (Test-Path $lines) {
            foreach ($line in Get-Content $lines) {
                $arguments = $line.Split(' ')
                if ($ok) { cargo add --quiet @arguments; $ok = $LASTEXITCODE -eq 0 }
            }
        }
        $extra = Join-Path $source 'Cargo.toml'
        if ($ok -and (Test-Path $extra)) {
            Write-Text $manifest ((Read-Text $manifest).TrimEnd() + "`n`n" + (Read-Text $extra))
        }
        if ($ok) { cargo metadata --quiet --format-version 1 | Out-Null; $ok = $LASTEXITCODE -eq 0 }
        if (-not $ok) {
            foreach ($file in $old.Keys) {
                if ($null -ne $old[$file]) { [System.IO.File]::WriteAllBytes($file, $old[$file]) }
                elseif (Test-Path $file) { Remove-Item $file }
            }
            Stop-WithError "$Addon was not added (see above). The project is as it was."
        }
        $after = Join-Path $source 'after.ps1'
        if (Test-Path $after) { & $after }
    } finally { Pop-Location }
    Write-Host "Added $Addon." -ForegroundColor Green
}

$Words = @($Words | Where-Object { $_ })
$name = $null
$addons = $Words
if (-not $Add) {
    if (-not $Words) {
        Write-Host "rgnew <name> [add-ons]    create a project`nrgnew -Add <add-ons>       add to the project in this folder`n`nadd-ons: $($known -join ', ')"
        exit 1
    }
    $name = $Words[0]
    $addons = @($Words | Select-Object -Skip 1)
}
foreach ($addon in $addons) {
    if ($addon -notin $known) { Stop-WithError "there is no add-on called '$addon'. There is: $($known -join ', ')." }
}

$project = (Get-Location).Path
if ($name) {
    if ($name -cnotmatch '^[a-z][a-z0-9]*([-_][a-z0-9]+)*$') { Stop-WithError "'$name' is not a good name. Use lowercase letters, digits and hyphens, like my-app." }
    if ($name -eq 'goose') { Stop-WithError "'goose' is the name of an add-on. Pick another name." }
    $project = Join-Path $project $name
    cargo new --quiet $project
    if ($LASTEXITCODE) { exit 1 }
    $manifest = Join-Path $project 'Cargo.toml'
    Write-Text $manifest ((Read-Text $manifest).TrimEnd() + "`n`n[profile.release]`nlto = `"fat`"`ncodegen-units = 1`ntrim-paths = `"all`"`n")
    Write-Text (Join-Path $project '.gitattributes') "* text=auto eol=lf`n"
} elseif (-not (Test-Path 'Cargo.toml')) {
    Stop-WithError 'there is no Cargo.toml here. Run this in the project folder.'
}
foreach ($addon in $addons) { Add-Addon $project $addon }
if ($name) {
    Push-Location $project
    cargo metadata --quiet --format-version 1 | Out-Null
    Pop-Location
    Write-Host "Created $name. Next: cd $name, then cargo run" -ForegroundColor Green
}
exit 0
