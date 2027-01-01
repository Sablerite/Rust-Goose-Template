# Creates throwaway projects with every add-on, then builds, tests and runs
# them, all at once. Run it with: pwsh scripts\selftest.ps1 [part]
# The Android app is built, but not started on a phone.
param([string]$Part)

$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$rgnew = Join-Path $root 'new-project.ps1'
$parts = 'command', 'goose', 'desktop', 'game', 'android'

if (-not $Part) {
    $shell = (Get-Process -Id $PID).Path
    $runs = foreach ($name in $parts) {
        $log = Join-Path ([IO.Path]::GetTempPath()) "rgt-selftest-$name.log"
        $process = Start-Process $shell "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`" $name" -PassThru -NoNewWindow -RedirectStandardOutput $log -RedirectStandardError "$log.err"
        $null = $process.Handle
        @{ Name = $name; Process = $process; Log = $log }
    }
    $failed = 0
    foreach ($run in $runs) {
        $run.Process.WaitForExit()
        if ($run.Process.ExitCode) {
            $failed++
            Write-Host "FAILED $($run.Name)" -ForegroundColor Red
            Get-Content $run.Log, "$($run.Log).err" | Select-Object -Last 60
        } else { Write-Host "ok     $($run.Name)" -ForegroundColor Green }
    }
    exit $failed
}

# The space in the path is there on purpose.
$work = Join-Path ([IO.Path]::GetTempPath()) "rgt selftest $Part"
if (Test-Path $work) { Remove-Item $work -Recurse -Force }
New-Item -ItemType Directory $work | Out-Null
Set-Location $work
$env:CARGO_TARGET_DIR = Join-Path $root "target\$Part"

function Assert-That($Condition, [string]$What) {
    if (-not $Condition) { Write-Host "FAILED: $What"; exit 1 }
    Write-Host "ok: $What"
}
function New-Project {
    & $rgnew @args
    Assert-That ($LASTEXITCODE -eq 0) "rgnew $args"
}
function Invoke-Cargo {
    cargo @args 2>&1 | ForEach-Object { "$_" } | Tee-Object -Variable lines | Out-Host
    Assert-That ($LASTEXITCODE -eq 0) "cargo $args"
    Assert-That (-not ($lines -match '^warning' -notmatch 'unused dependency|\(manifest\)')) "no warnings from cargo $args"
}
function Wait-Until([scriptblock]$Condition) {
    foreach ($i in 1..100) { if (& $Condition) { return $true }; Start-Sleep -Milliseconds 100 }
    return $false
}
# Starts a windowed program, runs $Body with its process, and closes it.
function Test-Window([string]$Name, [scriptblock]$Body) {
    $exe = Join-Path $env:CARGO_TARGET_DIR "debug\$Name.exe"
    $app = Start-Process $exe -PassThru -RedirectStandardError (Join-Path $work 'stderr.txt')
    $null = $app.Handle
    try {
        $title = { param($Text) Wait-Until { $app.Refresh(); $app.MainWindowTitle -like $Text } }
        Assert-That (& $title $Name) "the window opens and is called $Name"
        & $Body $title
        [void]$app.CloseMainWindow()
        Assert-That ($app.WaitForExit(5000) -and $app.ExitCode -eq 0) 'the window closes cleanly'
    } finally { if (-not $app.HasExited) { $app.Kill() } }
}

switch ($Part) {
    'command' {
        New-Project my-app
        Set-Location my-app
        Invoke-Cargo run
        git add -A
        git -c user.name=t -c user.email=t@example.invalid commit -qm first
        Invoke-Cargo build
        Assert-That (-not (git status --porcelain)) 'git stays clean after a build'

        Set-Content src\main.rs 'fn main() { println!("mine"); }'
        & $rgnew -Add desktop
        Assert-That ((Get-Content src\main.rs -Raw) -match 'mine') 'an add-on leaves my main.rs alone'
        Assert-That (Test-Path src\main.desktop.rs) 'and puts its own next to it'

        New-Item -ItemType Directory goose | Out-Null
        Set-Content goose\lib.goose '// mine'
        $before = Get-Content Cargo.toml -Raw
        & (Get-Process -Id $PID).Path -NoProfile -ExecutionPolicy Bypass -File $rgnew -Add goose
        Assert-That ($LASTEXITCODE -eq 1) 'an add-on never overwrites a file'
        Assert-That ((Get-Content Cargo.toml -Raw) -eq $before -and -not (Test-Path goose\Cargo.toml)) 'and then changes nothing'

        Set-Location $work
        foreach ($bad in 'My-App', '1app', 'a b', 'goose', 'fn', 'my-app') {
            & (Get-Process -Id $PID).Path -NoProfile -ExecutionPolicy Bypass -File $rgnew $bad
            Assert-That ($LASTEXITCODE -eq 1) "refuses the name '$bad'"
        }
        powershell -NoProfile -ExecutionPolicy Bypass -File $rgnew old-shell goose
        Assert-That ($LASTEXITCODE -eq 0) 'works in Windows PowerShell'
    }
    'goose' {
        New-Project with-goose
        Set-Location with-goose
        & $rgnew -Add goose
        Assert-That ($LASTEXITCODE -eq 0) 'Goose is added to an existing project'
        Invoke-Cargo run --release --example speed
        Get-Content "$PSScriptRoot\goose-check\lib.goose" -Raw | Set-Content goose\lib.goose -NoNewline
        Copy-Item "$PSScriptRoot\goose-check\tests" . -Recurse
        Invoke-Cargo test --test goose
        Invoke-Cargo test --release --test goose
        Invoke-Cargo test --doc -p goose
        Add-Content goose\lib.goose 'export fn broken() -> i64 { return "text" }'
        $text = (cargo build 2>&1 | ForEach-Object { "$_" }) -join "`n"
        Assert-That ($LASTEXITCODE -and $text -match 'lib\.goose:\d+') 'a Goose mistake shows its file and line'
    }
    'desktop' {
        New-Project my-window desktop
        Set-Location my-window
        Invoke-Cargo clippy
        Invoke-Cargo build
        Test-Window my-window {}
    }
    'android' {
        New-Project my-phone android goose
        Set-Location my-phone
        # Keeps the compiled libraries between runs.
        New-Item -ItemType Directory -Force $env:CARGO_TARGET_DIR | Out-Null
        New-Item -ItemType Junction target -Target $env:CARGO_TARGET_DIR | Out-Null
        $library = Get-Content src\lib.rs -Raw
        Set-Content src\lib.rs $library.Replace('from Rust")', 'from {}", goose::Goose::start().dot(&[1.0], &[1.0]))')
        Invoke-Cargo clippy
        if (-not $env:JAVA_HOME) { $env:JAVA_HOME = "$env:ProgramFiles\Android\Android Studio\jbr" }
        if (-not $env:ANDROID_HOME) { $env:ANDROID_HOME = "$env:LOCALAPPDATA\Android\Sdk" }
        & android\gradlew.bat --no-daemon -p android --console plain assembleDebug assembleRelease
        $built = $LASTEXITCODE -eq 0
        [IO.Directory]::Delete((Join-Path (Get-Location) 'target'))
        Assert-That $built 'the debug and release apps build'
        foreach ($kind in 'debug', 'release') {
            $apk = Get-ChildItem android\app\build\outputs\apk\$kind -Filter *.apk
            Add-Type -AssemblyName System.IO.Compression.FileSystem
            $zip = [IO.Compression.ZipFile]::OpenRead($apk.FullName)
            $names = $zip.Entries.FullName
            $zip.Dispose()
            Assert-That ('lib/arm64-v8a/libapp.so' -in $names -and 'lib/x86_64/libapp.so' -in $names) "the $kind app holds the Rust library ($([int]($apk.Length / 1MB)) MB)"
        }
        Assert-That ((git status --porcelain --untracked-files=all) -notmatch 'build/|\.gradle/|target') 'git ignores the build output'
    }
    'game' {
        New-Project my-game game goose
        Set-Location my-game
        cargo fmt --check
        Assert-That ($LASTEXITCODE -eq 0) 'the code is formatted'
        Invoke-Cargo clippy
        Invoke-Cargo build
        $shader = Join-Path (Get-Location) 'src\rect.wgsl'
        $good = [IO.File]::ReadAllText($shader)
        Test-Window my-game {
            param($Title)
            [IO.File]::WriteAllText($shader, $good.Replace('in.color;', 'in.colour;'))
            Assert-That (& $Title '*rect.wgsl is broken*') 'a broken shader is reported in the title'
            Assert-That ((Get-Content "$work\stderr.txt" -Raw) -match 'src/rect\.wgsl:\d+:\d+: .*colour') 'and in the terminal, with its line'
            [IO.File]::WriteAllText($shader, $good)
            Assert-That (& $Title 'my-game') 'the repaired shader loads without a restart'
        }
    }
}
Assert-That (-not (Get-ChildItem $work -Recurse -File -Force | Where-Object FullName -NotMatch '[\\/]\.git[\\/]' | Select-String 'rgt-app|rgt_app|rgnew' -List)) 'no trace of the template is left'
Set-Location $root
Remove-Item $work -Recurse -Force
exit 0
