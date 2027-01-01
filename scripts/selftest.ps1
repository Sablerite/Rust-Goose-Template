# Checks the template end to end: generates a throwaway project in a temp
# folder whose path contains a space, renames it with `just rename-app` to a
# hyphenated name that has a digit, then runs that project's full `just ci`
# plus a few extra checks.
# The folder is deleted when everything passes and kept when something fails.
# Run it with `just selftest`.

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$env:GIT_CONFIG_COUNT = '2'
$env:GIT_CONFIG_KEY_0 = 'user.name'
$env:GIT_CONFIG_VALUE_0 = 'selftest'
$env:GIT_CONFIG_KEY_1 = 'user.email'
$env:GIT_CONFIG_VALUE_1 = 'selftest@example.invalid'
# Generated as `my-ap` (a "typo" whose fix, my-app, appears in the docs as an
# example that the rename must leave alone), then renamed to $name.
$oldName = 'my-ap'
$name = 'selftest-app2'
$parent = Join-Path ([System.IO.Path]::GetTempPath()) ('rgt selftest ' + [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Path $parent | Out-Null
# The project folder keeps the generated name; renaming it is left to the user.
$project = Join-Path $parent $oldName

function Stop-Selftest([string]$Message) {
    Write-Host "selftest FAILED: $Message" -ForegroundColor Red
    Write-Host "The project is kept for inspection: $project"
    exit 1
}

function Invoke-Step([string]$Label, [scriptblock]$Step) {
    Write-Host "== $Label" -ForegroundColor Cyan
    & $Step
    if ($LASTEXITCODE) { Stop-Selftest "$Label (exit $LASTEXITCODE)" }
}

Invoke-Step 'generate the project' { & (Join-Path $root 'new-project.ps1') $oldName -Path $parent -SkipDoctor }

Write-Host '== no placeholder left in names or contents' -ForegroundColor Cyan
$placeholders = @('rgt-app', 'rgt_app', 'Rgt App')
$badNames = Get-ChildItem -Path $project -Recurse -Force | Where-Object { $_.Name -match 'rgt' }
if ($badNames) { Stop-Selftest ('placeholder in names: ' + ($badNames.FullName -join ', ')) }
$badText = Get-ChildItem -Path $project -Recurse -File -Force |
    Where-Object { $_.FullName -notmatch '[\\/](target|\.git)[\\/]' } |
    Select-String -Pattern $placeholders -SimpleMatch -List
if ($badText) { Stop-Selftest ('placeholder in contents: ' + (($badText | ForEach-Object { $_.Path }) -join ', ')) }

Write-Host '== a clean slate: nothing about the template, empty record folders' -ForegroundColor Cyan
$traces = Get-ChildItem -Path $project -Recurse -File -Force |
    Where-Object { $_.FullName -notmatch '[\\/](target|\.git)[\\/]' } |
    Select-String -Pattern 'template', 'rgnew', 'install.ps1' -SimpleMatch -List
if ($traces) { Stop-Selftest ('mentions of the template in: ' + (($traces | ForEach-Object { $_.Path }) -join ', ')) }
foreach ($record in @('docs\design\.gitkeep', '.claude\handoff\HANDOFF.md')) {
    $file = Join-Path $project $record
    if (-not (Test-Path $file)) { Stop-Selftest "missing $record" }
    if ((Get-Item $file).Length -ne 0) { Stop-Selftest "$record is not empty" }
}
$extra = @(Get-ChildItem -Path (Join-Path $project 'docs\design'), (Join-Path $project '.claude') -Recurse -File -Force |
    Where-Object { $_.Name -notin @('.gitkeep', 'HANDOFF.md') })
if ($extra.Count) { Stop-Selftest ('template history was copied: ' + ($extra.FullName -join ', ')) }

Write-Host '== standard folders, each with a README, and git handles asset files' -ForegroundColor Cyan
foreach ($doc in @('assets\README.md', 'config\README.md', 'data\README.md', 'platform\README.md', 'docs\CONVENTIONS.md')) {
    $file = Join-Path $project $doc
    if (-not (Test-Path $file) -or (Get-Item $file).Length -eq 0) { Stop-Selftest "missing or empty $doc" }
}
if (-not (Test-Path (Join-Path $project '.git'))) { Stop-Selftest 'the project is not a git repository' }
foreach ($model in @('assets/models/ship.obj', 'data/fixtures/cube.obj', 'assets-src/ship.obj')) {
    git -C $project check-ignore -q $model
    if ($LASTEXITCODE -eq 0) { Stop-Selftest "git ignores the .obj model $model" }
}
git -C $project check-ignore -q crates/stray.obj
if ($LASTEXITCODE -ne 0) { Stop-Selftest 'git no longer ignores stray compiler .obj files' }
foreach ($asset in @('assets/a.png', 'assets/a.ogg', 'assets/a.ttf', 'assets/a.glb', 'assets/a.ktx2', 'assets/a.bin', 'assets/a.psd', 'assets/a.mp4', 'assets/a.spv')) {
    $attr = git -C $project check-attr binary -- $asset
    if ($attr -notmatch ': set$') { Stop-Selftest "$asset is not marked binary ($attr)" }
}
# Text asset formats must stay text (line endings normalized, diffs readable).
foreach ($asset in @('assets/a.obj', 'assets/a.gltf', 'assets/a.svg', 'assets/a.wgsl', 'config/a.toml')) {
    $attr = git -C $project check-attr text -- $asset
    if ($attr -notmatch ': auto$') { Stop-Selftest "$asset is no longer treated as text ($attr)" }
}
$global:LASTEXITCODE = 0

Write-Host '== renaming picks the right form of the name for each place it appears' -ForegroundColor Cyan
. (Join-Path $project 'scripts\project-name.ps1')
$renameCases = @(
    # A one-word name becoming two words: code needs the snake form.
    @('game', 'space-game', 'use game_core::run;', 'use space_game_core::run;'),
    @('game', 'space-game', 'export "game_saxpy" fn', 'export "space_game_saxpy" fn'),
    @('game', 'space-game', 'links = "game_goose"', 'links = "space_game_goose"'),
    @('game', 'space-game', 'allowlist("goose_init|game_.*")', 'allowlist("goose_init|space_game_.*")'),
    @('game', 'space-game', 'name = "game-core"', 'name = "space-game-core"'),
    @('game', 'space-game', 'cargo run -p game', 'cargo run -p space-game'),
    @('game', 'space-game', 'c"game"', 'c"space-game"'),
    @('game', 'space-game', '# Game manual', '# Space Game manual'),
    # Longer words that only contain the name are left alone.
    @('game', 'space-game', 'struct GameState; gameOver; gamepad; endgame; Games', 'struct GameState; gameOver; gamepad; endgame; Games'),
    # Two words: every form, and names that only start with it.
    @('my-ap', 'my-app2', 'my-ap-core my_ap_saxpy My Ap', 'my-app2-core my_app2_saxpy My App2'),
    @('my-ap', 'my-app2', 'a project named my-app; My App; MY_AP', 'a project named my-app; My App; MY_AP'),
    # A new name that contains the old one is not renamed twice.
    @('app', 'my-app', 'app_core app', 'my_app_core my-app')
)
foreach ($case in $renameCases) {
    $got = Rename-ProjectText -Text $case[2] -OldName $case[0] -NewName $case[1]
    if ($got -cne $case[3]) { Stop-Selftest ("renaming {0} -> {1}: '{2}' became '{3}', expected '{4}'" -f $case[0], $case[1], $case[2], $got, $case[3]) }
}
foreach ($fixed in @('src', 'lib', 'build', 'tests', 'assets', 'data', 'config', 'docs', 'scripts', 'platform', 'crates', 'target', 'cc', 'bindgen')) {
    if (-not (Test-ProjectName $fixed)) { Stop-Selftest "'$fixed' is accepted as a project name, but the project already uses it" }
}

Push-Location $project
try {
    Write-Host '== just rename-app refuses to run with uncommitted changes' -ForegroundColor Cyan
    $scratch = Join-Path $project 'scratch.txt'
    Set-Content -Path $scratch -Value 'uncommitted'
    $refusal = just rename-app $name 2>&1 | Out-String
    if ($LASTEXITCODE -eq 0 -or $refusal -notmatch 'uncommitted changes' -or (Test-Path (Join-Path $project "crates\$name"))) {
        Stop-Selftest "rename-app did not refuse to run with uncommitted changes: $refusal"
    }
    $forced = pwsh -NoLogo -NoProfile -File scripts/rename-app.ps1 $name -Force 2>&1 | Out-String
    if ($LASTEXITCODE -or $forced -match 'git checkout') { Stop-Selftest "a forced rename over uncommitted work failed or suggests discarding that work: $forced" }
    git checkout -q .
    git clean -fdq crates
    Remove-Item $scratch

    Invoke-Step "just rename-app $name" { just rename-app $name }

    Write-Host '== the old name is gone, and names that only start with it are intact' -ForegroundColor Cyan
    foreach ($folder in @($name, "$name-core")) {
        if (-not (Test-Path (Join-Path $project "crates\$folder"))) { Stop-Selftest "missing crates\$folder after the rename" }
    }
    $leftovers = Get-ChildItem -Path $project -Recurse -File -Force |
        Where-Object { $_.FullName -notmatch '[\\/](target|\.git|\.claude)[\\/]|[\\/]docs[\\/]design[\\/]' } |
        Select-String -CaseSensitive -List -Pattern '(?<![A-Za-z0-9_-])my-ap(?![a-z0-9])', '(?<![A-Za-z0-9_])my_ap(?![a-z0-9])', '(?<![A-Za-z0-9])My Ap(?![a-z0-9])'
    if ($leftovers) { Stop-Selftest ('the old name is left in: ' + (($leftovers | ForEach-Object { "$($_.Path):$($_.LineNumber)" }) -join ', ')) }
    $guide = Get-Content -Raw (Join-Path $project 'docs\CONVENTIONS.md')
    if (-not $guide.Contains('project named `my-app`')) { Stop-Selftest 'the rename changed my-app, a name that only starts with the old one' }

    Invoke-Step 'just ci (lint, Goose tests, Rust tests in debug and release, audit)' { just ci }
    Invoke-Step 'plain cargo test (threads instead of one process per test)' { cargo test --workspace -q }
    Invoke-Step 'the program runs' { cargo run -q -p $name }

    Write-Host '== the release program does not contain the build folder' -ForegroundColor Cyan
    cargo build -q --release
    $message = cargo build --release --message-format json 2>$null | ForEach-Object { $_ | ConvertFrom-Json } | Where-Object { $_.executable } | Select-Object -Last 1
    $bytes = [System.Text.Encoding]::Latin1.GetString([System.IO.File]::ReadAllBytes($message.executable))
    foreach ($folder in @((Split-Path -Leaf $parent), $env:USERNAME)) {
        if ($bytes.Contains($folder)) { Stop-Selftest "the release program contains '$folder'" }
    }

    Write-Host '== an export whose name ends in _g links' -ForegroundColor Cyan
    $snake = ConvertTo-SnakeName $name
    Add-Content "crates/$name-core/goose/bridge/lib.goose" "export `"${snake}_mass_g`" fn mass_g(x: f64) -> f64 { return x }"
    Set-Content "crates/$name-core/tests/suffix.rs" "#[test]`nfn links() {`n    ${snake}_core::testing::with_goose(|_| assert_eq!(unsafe { ${snake}_core::ffi::${snake}_mass_g(2.5) }, 2.5));`n}"
    Invoke-Step 'the export is callable' { cargo test -q -p "$name-core" --test suffix }

    Write-Host '== editing a Goose file rebuilds the bridge' -ForegroundColor Cyan
    $kernels = Join-Path $project "crates\$name-core\goose\kernels\kernels.goose"
    (Get-Item $kernels).LastWriteTime = Get-Date
    $log = cargo build -p "$name-core" -v 2>&1 | Out-String
    # Cargo 1.100 renamed the build script's executable from build-script-build
    # to build_script_build; accept either.
    if ($log -notmatch 'build[-_]script[-_]build') { Stop-Selftest 'the build script did not run again after a Goose edit' }
} finally {
    Pop-Location
}

Remove-Item -Recurse -Force $parent
Write-Host ''
Write-Host 'selftest passed: the template generates a project that passes every check.' -ForegroundColor Green
