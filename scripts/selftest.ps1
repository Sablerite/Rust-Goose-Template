# Creates throwaway projects with every add-on, then builds, tests and runs
# them, all at once. Run it with: pwsh scripts\selftest.ps1 [part]
# The Android app is built, but not started on a phone.
param([string]$Part)

$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$rgnew = Join-Path $root 'new-project.ps1'
$parts = 'command', 'goose', 'desktop', 'game', 'android', 'menu'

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
    Assert-That (-not (@($lines) -match '^warning' -notmatch 'unused dependency|\(manifest\)')) "no warnings from cargo $args"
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

# Runs rgnew in a console of its own, without a window, and presses keys in it.
function Invoke-Menu([string]$Shell, [string]$Arguments, [string]$Keys, [string]$Folder = $work) {
    $start = New-Object Diagnostics.ProcessStartInfo $Shell, "-NoProfile -ExecutionPolicy Bypass -File `"$rgnew`" $Arguments"
    # Started through the shell, it gets a console of its own instead of this output.
    $start.UseShellExecute = $true
    $start.WindowStyle = 'Hidden'
    $start.WorkingDirectory = $Folder
    $app = [Diagnostics.Process]::Start($start)
    try {
        [void][Keys]::FreeConsole()
        Assert-That (Wait-Until { [Keys]::AttachConsole($app.Id) }) "$Shell rgnew $Arguments starts"
        foreach ($key in $Keys.Split(' ')) {
            $code = @{ up = 38; down = 40; space = 32; enter = 13; esc = 27 }[$key]
            if ($key -like 'see:*') {
                $text = $key.Substring(4).Replace('_', ' ')
                $seen = Wait-Until { [Keys]::Screen().Contains($text) }
                if (-not $seen) { Write-Host ([Keys]::Screen()) }
                Assert-That $seen "the screen says '$text'"
                if ($env:SHOW_MENU) { Write-Host ([Keys]::Screen()) }
            } elseif ($code) { [Keys]::Press($code, [char]$(if ($code -in 38, 40) { 0 } else { $code })) }
            else { foreach ($char in $key.ToCharArray()) { [Keys]::Press(0, $char) } }
        }
        Assert-That ($app.WaitForExit(60000)) 'and finishes'
        return $app.ExitCode
    } finally {
        [void][Keys]::FreeConsole()
        if (-not $app.HasExited) { $app.Kill($true) }
    }
}

switch ($Part) {
    'menu' {
        Add-Type @'
using System; using System.Runtime.InteropServices;
public static class Keys {
    [StructLayout(LayoutKind.Explicit, CharSet = CharSet.Unicode)] struct Record {
        [FieldOffset(0)] public short Type; [FieldOffset(4)] public int Down; [FieldOffset(8)] public short Repeat;
        [FieldOffset(10)] public short Code; [FieldOffset(12)] public short Scan; [FieldOffset(14)] public char Char; [FieldOffset(16)] public int State;
    }
    [DllImport("kernel32")] public static extern bool FreeConsole();
    [DllImport("kernel32")] public static extern bool AttachConsole(int id);
    [DllImport("kernel32", CharSet = CharSet.Unicode)] static extern IntPtr CreateFileW(string name, uint access, uint share, IntPtr a, uint mode, uint flags, IntPtr t);
    [DllImport("kernel32")] static extern bool CloseHandle(IntPtr h);
    [DllImport("kernel32", CharSet = CharSet.Unicode)] static extern bool WriteConsoleInputW(IntPtr h, Record[] r, int n, out int done);
    [DllImport("kernel32", CharSet = CharSet.Unicode)] static extern bool ReadConsoleOutputCharacterW(IntPtr h, [Out] char[] text, int n, int at, out int done);
    [DllImport("kernel32")] static extern bool GetConsoleScreenBufferInfo(IntPtr h, [Out] short[] info);
    public static string Screen() {
        IntPtr h = CreateFileW("CONOUT$", 0xC0000000, 3, IntPtr.Zero, 3, 0, IntPtr.Zero);
        var info = new short[11]; GetConsoleScreenBufferInfo(h, info);
        int width = info[0], done; var all = new System.Text.StringBuilder();
        for (int y = 0; y < 40; y++) { var line = new char[width]; if (!ReadConsoleOutputCharacterW(h, line, width, y << 16, out done)) break; all.AppendLine(new string(line, 0, done).TrimEnd('\0', ' ')); }
        CloseHandle(h);
        return all.ToString().TrimEnd();
    }
    public static void Press(int code, char c) {
        IntPtr h = CreateFileW("CONIN$", 0xC0000000, 3, IntPtr.Zero, 3, 0, IntPtr.Zero);
        var r = new Record[2]; int done;
        for (int i = 0; i < 2; i++) { r[i].Type = 1; r[i].Down = 1 - i; r[i].Repeat = 1; r[i].Code = (short)code; r[i].Char = c; }
        bool ok = WriteConsoleInputW(h, r, 2, out done);
        CloseHandle(h);
        if (!ok) throw new Exception("could not press a key");
    }
}
'@
        $null | pwsh -NoProfile -File $rgnew | Out-Null
        Assert-That ($LASTEXITCODE -eq 1) 'without a terminal it does not wait for keys'
        $known = @(Get-ChildItem (Join-Path $root 'addons') -Directory | ForEach-Object { $_.Name })
        $toGoose = 'down ' * ($known.IndexOf('goose') + 1)
        foreach ($shell in 'pwsh', 'powershell') {
            # Run in this order: the later steps use the projects made before them.
            $code = Invoke-Menu $shell "plain-$shell" 'see:just_plain_Rust enter' | Select-Object -Last 1
            Assert-That ($code -eq 0 -and (Test-Path "plain-$shell\Cargo.toml") -and -not (Test-Path "plain-$shell\goose")) 'Enter at once makes a plain project'
            $code = Invoke-Menu $shell '' "see:Project_name Bad enter see:not_a_good_name one-$shell enter see:just_plain_Rust ${toGoose}see:Enter_adds:_goose enter" | Select-Object -Last 1
            Assert-That ($code -eq 0 -and (Test-Path "one-$shell\goose\lib.goose")) 'it asks for a name, and Enter takes the highlighted add-on'
            $code = Invoke-Menu $shell "two-$shell" "see:just_plain_Rust ${toGoose}space up space down down see:Enter_adds:_game,_goose enter" | Select-Object -Last 1
            Assert-That ($code -eq 0 -and (Test-Path "two-$shell\goose\lib.goose") -and (Test-Path "two-$shell\src\gfx.rs")) 'Space ticks several'
            $code = Invoke-Menu $shell "no-$shell" 'see:just_plain_Rust down space esc' | Select-Object -Last 1
            Assert-That ($code -eq 1 -and -not (Test-Path "no-$shell")) 'Esc makes nothing'
            $code = Invoke-Menu $shell '' 'see:Project_name enter' | Select-Object -Last 1
            Assert-That ($code -eq 1) 'an empty name cancels'
            $code = Invoke-Menu $shell "plain-$shell" 'see:add_to_plain- up see:Enter_adds:_goose enter' | Select-Object -Last 1
            Assert-That ($code -eq 0 -and (Test-Path "plain-$shell\goose\lib.goose")) 'the name of an existing project adds to it'
            $code = Invoke-Menu $shell '' 'see:already_has:_goose up see:Enter_adds:_game enter' "$work\plain-$shell" | Select-Object -Last 1
            Assert-That ($code -eq 0 -and (Test-Path "plain-$shell\src\gfx.rs")) 'rgnew in a project folder adds to that project'
        }
    }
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
        New-Item -ItemType Directory not-rust | Out-Null
        foreach ($bad in 'My-App2', '1app', 'a b', 'goose', 'fn', 'not-rust') {
            & (Get-Process -Id $PID).Path -NoProfile -ExecutionPolicy Bypass -File $rgnew $bad
            Assert-That ($LASTEXITCODE -eq 1) "refuses the name '$bad'"
        }
        Assert-That (-not (Get-ChildItem not-rust -Force)) 'and leaves a folder that is not a project alone'
        powershell -NoProfile -ExecutionPolicy Bypass -File $rgnew old-shell goose
        Assert-That ($LASTEXITCODE -eq 0) 'works in Windows PowerShell'
        $before = Get-Content old-shell\Cargo.toml -Raw
        $text = & $rgnew old-shell goose 6>&1 | Out-String
        Assert-That ($LASTEXITCODE -eq 0 -and $text -match 'already in this project' -and (Get-Content old-shell\Cargo.toml -Raw) -eq $before) 'an add-on is never added twice'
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
