<#
.SYNOPSIS
Installs what the template needs and adds the rgnew command. It skips whatever
is already there, so it is safe to run again, for example after moving this folder.

.EXAMPLE
powershell -ExecutionPolicy Bypass -File setup.ps1
Rust, the C++ build tools, Git and rgnew. Enough for plain, game and desktop projects.

.EXAMPLE
powershell -ExecutionPolicy Bypass -File setup.ps1 goose android
The same, plus the tools of those add-ons.
#>
param([Parameter(ValueFromRemainingArguments = $true)][ValidateSet('goose', 'android')][string[]]$For)

$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = 'Tls12'
$ProgressPreference = 'SilentlyContinue'

function Update-Path {
    $env:Path = $env:Path, [Environment]::GetEnvironmentVariable('Path', 'Machine'), [Environment]::GetEnvironmentVariable('Path', 'User') -join ';'
}
function Test-Command([string]$Name) { [bool](Get-Command $Name -ErrorAction SilentlyContinue) }
function Install-Tool([string]$What, [bool]$Present, [string]$Id, [string[]]$More) {
    if ($Present) { Write-Host "ok       $What"; return }
    Write-Host "install  $What" -ForegroundColor Cyan
    winget install --exact --id $Id --source winget --accept-package-agreements --accept-source-agreements @More
    if ($LASTEXITCODE) { throw "$What could not be installed (winget exit code $LASTEXITCODE). Run setup.ps1 again to retry." }
    Update-Path
}

if (-not (Test-Command winget)) { throw 'winget is missing. Install "App Installer" from the Microsoft Store, then run this again.' }
Update-Path

$vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
$cpp = (Test-Path $vswhere) -and (& $vswhere -products * -latest -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath)
Install-Tool 'Visual Studio C++ build tools' ([bool]$cpp) 'Microsoft.VisualStudio.BuildTools' @(
    '--override', '--passive --wait --norestart --add Microsoft.VisualStudio.Workload.VCTools --includeRecommended')
Install-Tool 'Git' (Test-Command git) 'Git.Git'
Install-Tool 'Rust' (Test-Command rustup) 'Rustlang.Rustup'
if (-not (Test-Command cargo)) { $env:Path += ";$HOME\.cargo\bin" }
if (-not ((rustup toolchain list) -match '^stable')) { rustup toolchain install stable }

if ($For -contains 'goose') {
    Install-Tool 'LLVM' (Test-Path "$env:ProgramFiles\LLVM\bin\clang-cl.exe") 'LLVM.LLVM'
    if (Test-Command goose) { Write-Host 'ok       Goose' } else {
        Write-Host 'install  Goose' -ForegroundColor Cyan
        $from = 'https://github.com/aardappel/goose/releases/latest/download'
        $temp = Join-Path ([IO.Path]::GetTempPath()) ('goose-' + [guid]::NewGuid())
        New-Item -ItemType Directory $temp | Out-Null
        try {
            Invoke-WebRequest "$from/SHA256SUMS" -OutFile "$temp\sums" -UseBasicParsing
            $line = Get-Content "$temp\sums" | Where-Object { $_ -match 'windows-x64\.zip$' } | Select-Object -First 1
            if (-not $line) { throw 'The latest Goose release has no Windows download.' }
            $hash, $file = $line -split '\s+\*?'
            Invoke-WebRequest "$from/$file" -OutFile "$temp\$file" -UseBasicParsing
            if ((Get-FileHash "$temp\$file").Hash -ne $hash) { throw 'The Goose download is damaged. Run setup.ps1 again.' }
            Expand-Archive "$temp\$file" "$temp\out"
            $exe = Get-ChildItem "$temp\out" -Recurse -Filter goose.exe | Select-Object -First 1
            $target = Join-Path $env:LOCALAPPDATA 'Programs\goose'
            if (Test-Path $target) { throw "$target exists but goose is not on the PATH. Add it to the PATH, or remove that folder." }
            New-Item -ItemType Directory -Force (Split-Path $target) | Out-Null
            Move-Item $exe.DirectoryName $target
            $user = [Environment]::GetEnvironmentVariable('Path', 'User')
            [Environment]::SetEnvironmentVariable('Path', "$user;$target".TrimStart(';'), 'User')
            Update-Path
        } finally { Remove-Item $temp -Recurse -Force }
    }
}

$studioNote = $false
if ($For -contains 'android') {
    Install-Tool 'Android Studio' (Test-Path "$env:ProgramFiles\Android\Android Studio\jbr") 'Google.AndroidStudio'
    rustup target add aarch64-linux-android x86_64-linux-android
    if ($LASTEXITCODE) { throw 'The Android parts of Rust could not be installed. Run setup.ps1 again to retry.' }
    $studioNote = -not (Test-Path "$env:LOCALAPPDATA\Android\Sdk\licenses")
}

# rgnew goes into the profile of both kinds of PowerShell, between two markers.
$begin = '# >>> rust-goose-template >>>'
$end = '# <<< rust-goose-template <<<'
$command = (Join-Path $PSScriptRoot 'new-project.ps1').Replace("'", "''")
$block = "$begin`r`nfunction rgnew { & '$command' @args }`r`n$end"
$documents = [Environment]::GetFolderPath('MyDocuments')
foreach ($folder in 'PowerShell', 'WindowsPowerShell') {
    $file = Join-Path $documents "$folder\profile.ps1"
    $text = ''
    $encoding = New-Object System.Text.UTF8Encoding $true
    if (Test-Path $file) {
        $reader = New-Object System.IO.StreamReader $file, ([Text.Encoding]::Default), $true
        $text = $reader.ReadToEnd()
        $encoding = $reader.CurrentEncoding
        $reader.Close()
    }
    $pattern = '(?s)' + [regex]::Escape($begin) + '.*?' + [regex]::Escape($end)
    $new = if ($text -match $pattern) { [regex]::Replace($text, $pattern, $block.Replace('$', '$$')) }
    elseif ($text.Trim()) { $text.TrimEnd() + "`r`n`r`n$block`r`n" } else { "$block`r`n" }
    if ($new -ne $text) {
        New-Item -ItemType Directory -Force (Split-Path $file) | Out-Null
        [IO.File]::WriteAllText($file, $new, $encoding)
    }
}
Write-Host 'ok       rgnew'
if ((Get-ExecutionPolicy) -in 'Restricted', 'AllSigned', 'Undefined') {
    Write-Host 'PowerShell blocks scripts on this PC, so rgnew will not load. To allow your own: Set-ExecutionPolicy RemoteSigned -Scope CurrentUser' -ForegroundColor Yellow
}
if ($studioNote) { Write-Host 'Open Android Studio once and finish its first-run steps. They install the Android SDK.' -ForegroundColor Yellow }
Write-Host 'Done. Open a new terminal, then run: rgnew my-app' -ForegroundColor Green
