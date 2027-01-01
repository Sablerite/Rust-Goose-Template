<#
.SYNOPSIS
Creates a Rust project, or adds to one that exists. A menu offers the add-ons.

.EXAMPLE
rgnew
In a project's folder it adds to that project. Anywhere else it asks for a name first.

.EXAMPLE
rgnew my-app
Creates my-app, or adds to it if it is already here.

.EXAMPLE
rgnew my-game game goose
The same without the menu. In a project's own folder: rgnew -Add goose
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

function Get-PackageName([string]$Project) {
    $manifest = Join-Path $Project 'Cargo.toml'
    if (Test-Path $manifest) { [regex]::Match((Read-Text $manifest), '(?ms)^\[package\][^\[]*?^name\s*=\s*"([^"]+)"').Groups[1].Value }
}

# A project has an add-on when it has everything in the add-on's dependencies.txt.
function Test-Added([string]$Project, [string]$Addon) {
    $list = Join-Path $addonsDir "$Addon\dependencies.txt"
    if (-not (Test-Path $list)) { return $false }
    $manifest = Read-Text (Join-Path $Project 'Cargo.toml')
    foreach ($line in Get-Content $list) {
        $crate = if ($line -match '--path (\S+)') { Split-Path $Matches[1] -Leaf } else { [regex]::Match($line, '(?<!\S)[a-z][^\s@]*').Value }
        if ($manifest -notmatch "(?m)^(\[.*\.)?$([regex]::Escape($crate))(\]|\.|\s*=)") { return $false }
    }
    return $true
}

# An add-on is a folder of files to copy. Four of them are not copied: about.txt
# (its line in the menu), dependencies.txt (one `cargo add` per line), Cargo.toml
# (added to the project's) and after.ps1 (runs in the project at the end).
function Add-Addon([string]$Project, [string]$Addon) {
    $source = Join-Path $addonsDir $Addon
    $manifest = Join-Path $Project 'Cargo.toml'
    $lock = Join-Path $Project 'Cargo.lock'
    $name = Get-PackageName $Project

    $copies = @()
    foreach ($file in Get-ChildItem $source -Recurse -File -Force) {
        $relative = $file.FullName.Substring($source.Length + 1)
        if ($relative -in 'about.txt', 'dependencies.txt', 'Cargo.toml', 'after.ps1') { continue }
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

function Test-Interactive {
    try { -not ([Console]::IsInputRedirected -or [Console]::IsOutputRedirected) -and [Console]::WindowHeight -gt 0 } catch { $false }
}

# Lets the user pick add-ons with the arrow keys.
function Read-Addons([string]$Title, [string]$Plain, [string[]]$Offer) {
    $rows = @()
    if ($Plain) { $rows += @{ Name = ''; Label = 'plain'; About = $Plain } }
    foreach ($addon in $Offer) {
        $about = Join-Path $addonsDir "$addon\about.txt"
        $rows += @{ Name = $addon; Label = $addon; About = $(if (Test-Path $about) { (Read-Text $about).Trim() }) }
    }
    $pad = ($rows | ForEach-Object { $_.Label.Length } | Measure-Object -Maximum).Maximum
    $ticked = @()
    $at = 0
    Write-Host "`n$Title" -ForegroundColor Cyan
    Write-Host "Up/Down: move   Space: tick several   Enter: go   Esc: cancel`n" -ForegroundColor DarkGray
    $height = $rows.Count + 2
    Write-Host ("`n" * $height) -NoNewline
    $top = [Console]::CursorTop - $height
    [Console]::CursorVisible = $false
    try {
        while ($true) {
            # Without ticks, Enter takes the highlighted row.
            $chosen = if ($ticked) { @($Offer | Where-Object { $_ -in $ticked }) } else { @($rows[$at].Name | Where-Object { $_ }) }
            $width = [Math]::Max([Console]::WindowWidth - 1, 20)
            $lines = @(foreach ($row in $rows) {
                    $box = if (-not $row.Name) { '   ' } elseif ($row.Name -in $ticked) { '[x]' } else { '[ ]' }
                    "$box $($row.Label.PadRight($pad))  $($row.About)"
                }) + '' + "Enter adds: $(if ($chosen) { $chosen -join ', ' } else { 'nothing, just plain Rust' })"
            [Console]::SetCursorPosition(0, $top)
            for ($i = 0; $i -lt $lines.Count; $i++) {
                $line = $(if ($i -eq $at) { '> ' } else { '  ' }) + $lines[$i]
                $color = if ($i -eq $at) { @{ ForegroundColor = 'Green' } } else { @{} }
                Write-Host $line.PadRight($width).Substring(0, $width) @color
            }
            switch ([Console]::ReadKey($true).Key) {
                'UpArrow' { $at = ($at + $rows.Count - 1) % $rows.Count }
                'DownArrow' { $at = ($at + 1) % $rows.Count }
                'Spacebar' {
                    $name = $rows[$at].Name
                    $ticked = if (-not $name) { @() } elseif ($name -in $ticked) { @($ticked | Where-Object { $_ -ne $name }) } else { @($ticked) + $name }
                }
                'Enter' { return $chosen }
                'Escape' { Stop-Cancelled }
            }
        }
    } finally { [Console]::CursorVisible = $true }
}

function Stop-Cancelled {
    Write-Host 'Cancelled. Nothing was changed.' -ForegroundColor Yellow
    exit 1
}
function Get-NameProblem([string]$Name) {
    if ($Name -cnotmatch '^[a-z][a-z0-9]*([-_][a-z0-9]+)*$') { "'$Name' is not a good name. Use lowercase letters, digits and hyphens, like my-app." }
    elseif ($Name -eq 'goose') { "'goose' is the name of an add-on. Pick another name." }
}

$Words = @($Words | Where-Object { $_ })
$interactive = Test-Interactive
$project = (Get-Location).Path
$name = $null
$addons = $Words
if ($Add) {
    if (-not (Get-PackageName $project)) { Stop-WithError 'this folder is not a Rust project. Go to the project folder first.' }
} elseif ($Words) {
    $name = $Words[0]
    $addons = @($Words | Select-Object -Skip 1)
} elseif (-not $interactive) {
    Write-Host "rgnew <name> [add-ons]    create a project, or add to it if it exists`nrgnew -Add <add-ons>       add to the project in this folder`n`nadd-ons: $($known -join ', ')"
    exit 1
} elseif (-not (Get-PackageName $project)) {
    while (-not $name) {
        $name = (Read-Host 'Project name (empty to cancel)').Trim()
        if (-not $name) { Stop-Cancelled }
        $problem = Get-NameProblem $name
        if ($problem) { Write-Host $problem -ForegroundColor Yellow; $name = $null }
    }
}
foreach ($addon in $addons) {
    if ($addon -notin $known) { Stop-WithError "there is no add-on called '$addon'. There is: $($known -join ', ')." }
}

$create = $false
if ($name) {
    $project = Join-Path $project $name
    if (-not (Test-Path $project)) {
        $problem = Get-NameProblem $name
        if ($problem) { Stop-WithError $problem }
        $create = $true
    } elseif (-not (Get-PackageName $project)) {
        Stop-WithError "'$name' is already here and is not a Rust project, so it was left alone. Pick another name."
    }
}

$has = @(if (-not $create) { $known | Where-Object { Test-Added $project $_ } })
if (-not $addons -and -not $interactive -and -not $create) { Stop-WithError "name what to add: $($known -join ', ')." }
if (-not $addons -and $interactive) {
    $offer = @($known | Where-Object { $_ -notin $has })
    if (-not $offer) { Write-Host 'This project already has every add-on.'; exit 0 }
    $addons = @(if ($create) { Read-Addons "What should $name start with?" 'Just Rust. You can add the others later.' $offer }
    else { Read-Addons "What do you want to add to $(Get-PackageName $project)?$(if ($has) { " It already has: $($has -join ', ')." })" '' $offer })
}
foreach ($addon in $addons | Where-Object { $_ -in $has }) { Write-Host "$addon is already in this project." }
$addons = @($addons | Where-Object { $_ -notin $has })

if ($create) {
    cargo new --quiet $project
    if ($LASTEXITCODE) { exit 1 }
    $manifest = Join-Path $project 'Cargo.toml'
    Write-Text $manifest ((Read-Text $manifest).TrimEnd() + "`n`n[profile.release]`nlto = `"fat`"`ncodegen-units = 1`ntrim-paths = `"all`"`n")
    Write-Text (Join-Path $project '.gitattributes') "* text=auto eol=lf`n"
}
foreach ($addon in $addons) { Add-Addon $project $addon }
if ($create) {
    Push-Location $project
    cargo metadata --quiet --format-version 1 | Out-Null
    Pop-Location
    Write-Host "Created $name. Next: cd $name, then cargo run" -ForegroundColor Green
}
exit 0
