<#
.SYNOPSIS
Renames this project everywhere: crate folders, code, settings and docs.

.DESCRIPTION
Finds the current name from the crates folder, then replaces it with the
new name in its three forms (my-app, my_app, My App), whole names only,
and renames the crate folders. Design notes (docs/design/) and the working
notes folder keep the old name, like git history. Then it formats the code
and checks that the project still builds.

Nothing is changed until every check has passed, and if a file or folder
cannot be written part-way through, everything already changed is put
back. The project folder itself and any GitHub repository are not renamed;
the command prints how to do both. Run it with `just rename-app new-name`.

.PARAMETER NewName
The new name: lowercase letters, digits and single hyphens, starting with
a letter.

.PARAMETER Force
Rename even when git shows uncommitted changes, or when the project is not
a git repository. Without it, a rename only runs on a clean working tree,
so `git checkout .; git clean -fd crates` can undo it.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true, Position = 0)]
    [string]$NewName,
    [switch]$Force,
    # Anything else on the command line, caught so it gets a clear message.
    [Parameter(ValueFromRemainingArguments = $true)]
    [string[]]$Extra
)

$ErrorActionPreference = 'Stop'
$usage = 'Usage, from inside the project folder: just rename-app <new-name>   (for example: just rename-app my-app)'
if ($Extra -or $NewName -match '[\\/.]') {
    Write-Host 'error: rename-app takes only the new name. It renames the project you run it in, so there is no folder to give it.' -ForegroundColor Red
    Write-Host $usage
    exit 1
}
$root = (Resolve-Path -LiteralPath (Split-Path -Parent $PSScriptRoot)).Path.TrimEnd('\', '/')
. (Join-Path $PSScriptRoot 'project-name.ps1')
$undo = $null

function Stop-WithError([string]$Message) {
    Write-Host "error: $Message" -ForegroundColor Red
    exit 1
}

# --- The current name and the new one ----------------------------------------

# The current name is the X in the one crates\X-core folder that has a
# crates\X folder beside it (so a name ending in -core still works).
$crates = Join-Path $root 'crates'
$candidates = @(Get-ChildItem -LiteralPath $crates -Directory -ErrorAction SilentlyContinue | Where-Object {
        $_.Name.EndsWith('-core') -and
        (Test-Path -LiteralPath (Join-Path $crates $_.Name.Substring(0, $_.Name.Length - 5)) -PathType Container)
    })
if ($candidates.Count -ne 1) {
    Stop-WithError ('could not tell the current name: expected exactly one crates\<name>-core folder with crates\<name> beside it, found {0}.' -f $candidates.Count)
}
$oldName = $candidates[0].Name.Substring(0, $candidates[0].Name.Length - 5)

$problem = Test-ProjectName $NewName
if ($problem) { Stop-WithError $problem }
if ($NewName -ceq $oldName) { Stop-WithError ("the project is already named '{0}'." -f $oldName) }

# --- Only when the rename can be undone, unless forced ------------------------

$hasGit = (Test-Path -LiteralPath (Join-Path $root '.git')) -and [bool](Get-Command git -ErrorAction SilentlyContinue)
if ($hasGit) {
    $changes = git -C $root status --porcelain
    $gitFailed = [bool]$LASTEXITCODE
    if (-not $gitFailed -and -not $changes) { $undo = 'git checkout . ; git clean -fd crates' }
}
if (-not $Force) {
    if (-not $hasGit) {
        Stop-WithError 'this project is not a git repository, so a rename could not be undone. Run again with -Force to rename anyway.'
    }
    if ($gitFailed) { Stop-WithError 'git status failed, so it is not safe to rename. Fix the git error above, or run again with -Force.' }
    if ($changes) {
        Stop-WithError 'git shows uncommitted changes. Commit them first so the rename can be undone, or run again with -Force.'
    }
}
$undoHint = "To undo it, rename back: just rename-app $oldName -Force"
if ($undo) { $undoHint = "To undo it: $undo" }

# --- Work out every change before making any ---------------------------------

# Left alone: build output, git, the working notes (.claude), design notes,
# Cargo.lock (cargo rewrites it on the next build, so dependency names that
# happen to match the project name are never touched), and the two scripts
# that only hold example names.
function Test-Skipped([string]$FullName) {
    $relative = $FullName.Substring($root.Length + 1)
    $parts = @($relative -split '[\\/]')
    if ($parts[0] -in @('target', '.git', '.claude')) { return $true }
    if ($parts.Count -ge 2 -and $parts[0] -eq 'docs' -and $parts[1] -eq 'design') { return $true }
    return (($parts -join '/') -in @('Cargo.lock', 'scripts/project-name.ps1', 'scripts/rename-app.ps1'))
}

$all = @(Get-ChildItem -LiteralPath $root -Recurse -Force | Where-Object { -not (Test-Skipped $_.FullName) })

$edits = New-Object System.Collections.Generic.List[object]
foreach ($file in $all) {
    if ($file.PSIsContainer -or -not (Test-ProjectTextFile $file)) { continue }
    $text = [System.IO.File]::ReadAllText($file.FullName, [System.Text.Encoding]::UTF8)
    $new = Rename-ProjectText -Text $text -OldName $oldName -NewName $NewName
    if ($new -cne $text) { $edits.Add(@{ Path = $file.FullName; Old = $text; New = $new }) }
}

# Files and folders whose own names hold the old name, deepest first so a
# folder is renamed after everything inside it.
$moves = New-Object System.Collections.Generic.List[object]
$all | Sort-Object { $_.FullName.Length } -Descending | ForEach-Object {
    $newItemName = Rename-ProjectText -Text $_.Name -OldName $oldName -NewName $NewName
    if ($newItemName -cne $_.Name) {
        $moves.Add(@{ From = $_.FullName; Parent = (Split-Path -Parent $_.FullName); Old = $_.Name; New = $newItemName })
    }
}
foreach ($move in $moves) {
    if (Test-Path -LiteralPath (Join-Path $move.Parent $move.New)) {
        Stop-WithError ('{0} already exists. Nothing was changed.' -f (Join-Path $move.Parent $move.New).Substring($root.Length + 1))
    }
}

# Folders cannot be renamed while a program (an editor, a terminal, a running
# build) has something open inside them. Try each one now, before any file
# is touched, by renaming it away and back.
foreach ($move in $moves) {
    if (-not (Test-Path -LiteralPath $move.From -PathType Container)) { continue }
    $probe = $move.Old + '.rename-check'
    try {
        Rename-Item -LiteralPath $move.From -NewName $probe
    } catch {
        Stop-WithError ('{0} cannot be renamed right now; close any editor, terminal or program using it and run again. Nothing was changed.' -f $move.From.Substring($root.Length + 1))
    }
    for ($try = 1; $true; $try++) {
        try {
            Rename-Item -LiteralPath (Join-Path $move.Parent $probe) -NewName $move.Old
            break
        } catch {
            if ($try -ge 10) { Stop-WithError ('another program is holding {0} open, so it is still called {1}. Rename it back to {2}, then run again.' -f $move.Parent, $probe, $move.Old) }
            Start-Sleep -Milliseconds 200
        }
    }
}

# Old build output has the old name baked in (library and symbol names).
$target = Join-Path $root 'target'
if (Test-Path -LiteralPath $target) {
    try {
        Remove-Item -LiteralPath $target -Recurse -Force
    } catch {
        Stop-WithError 'could not delete target\ (is the program or an editor using it?). Close it and run again. Nothing was renamed.'
    }
}

# --- Make the changes, putting everything back if one fails ------------------

$utf8NoBom = New-Object System.Text.UTF8Encoding $false
$written = New-Object System.Collections.Generic.List[object]
$moved = New-Object System.Collections.Generic.List[object]
try {
    foreach ($edit in $edits) {
        [System.IO.File]::WriteAllText($edit.Path, $edit.New, $utf8NoBom)
        $written.Add($edit)
    }
    foreach ($move in $moves) {
        Rename-Item -LiteralPath $move.From -NewName $move.New
        $moved.Add($move)
    }
} catch {
    $failure = $_.Exception.Message
    for ($i = $moved.Count - 1; $i -ge 0; $i--) {
        $move = $moved[$i]
        try { Rename-Item -LiteralPath (Join-Path $move.Parent $move.New) -NewName $move.Old } catch { }
    }
    foreach ($edit in $written) {
        try { [System.IO.File]::WriteAllText($edit.Path, $edit.Old, $utf8NoBom) } catch { }
    }
    Stop-WithError ("the rename failed part-way ({0}). Everything already changed was put back; check with ``git status``." -f $failure)
}

Write-Host ("Renamed {0} to {1}: {2} files edited, {3} files or folders renamed." -f $oldName, $NewName, $edits.Count, $moves.Count) -ForegroundColor Green
foreach ($move in $moves) {
    Write-Host ('  {0} -> {1}' -f $move.From.Substring($root.Length + 1), $move.New)
}

# --- Format and check ----------------------------------------------------------

Push-Location -LiteralPath $root
try {
    # The new name changes line lengths, so re-wrap both languages.
    if (Get-Command just -ErrorAction SilentlyContinue) { just fmt } else { cargo fmt --all }
    if ($LASTEXITCODE) { Stop-WithError "formatting failed after the rename. $undoHint" }
    Write-Host 'Checking that the project still builds...'
    cargo check --workspace --all-targets -q
    if ($LASTEXITCODE) {
        Stop-WithError "the project no longer builds after the rename. ``git diff`` shows every change. $undoHint"
    }
} finally {
    Pop-Location
}

# --- What is left to do by hand ----------------------------------------------

Write-Host ''
Write-Host 'Done. Review the changes with `git diff`, then commit them.'
Write-Host $undoHint
if ((Split-Path -Leaf $root) -ceq $oldName) {
    Write-Host 'The project folder still has the old name. Rename it from its parent folder:'
    Write-Host ('  cd ..; Rename-Item "{0}" "{1}"' -f $oldName, $NewName)
}
if ($hasGit) {
    if ((git -C $root remote) -contains 'origin') {
        $remote = git -C $root remote get-url origin
        Write-Host ('The git remote still points to {0}.' -f $remote)
        Write-Host 'If you rename the repository on GitHub, update it with: git remote set-url origin <new url>'
    }
}
$global:LASTEXITCODE = 0
exit 0
