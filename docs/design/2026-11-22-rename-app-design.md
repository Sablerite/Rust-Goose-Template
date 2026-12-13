# Renaming a project after it is made: design

Date: 2026-11-22

## Why

A typo in `rgnew my-ap` leaves the wrong name in the folder names, crate
names, Goose export names, docs and lock file. Fixing it by hand means
finding every form of the name, and missing one breaks the build or leaves
the old name behind. Every generated project gets one command that does it.

## What it does

`just rename-app <new-name>` (optionally `-Force`), run in the project:

1. Finds the current name from the one `crates/*-core` folder (and checks
   `crates/<name>` exists beside it).
2. Checks the new name with the same rules `rgnew` uses. The rules live in
   one shared script, `scripts/project-name.ps1`, which ships with every
   project and which the generator also loads, so the two cannot drift.
3. Refuses to run when git shows uncommitted changes, so `git checkout .`
   (plus deleting the new crate folders) undoes a rename. `-Force` skips
   this check.
4. Replaces the three forms (`my-ap`, `my_ap`, `My Ap`) in every text file
   the generator treats as text, matching **whole names only**: a name
   preceded by a letter, digit or `_` (or `-` for the hyphen form), or
   followed by a lowercase letter or digit, is left alone. So `my-app` in
   the guide survives renaming `my-ap`, while `my-ap-core` and
   `my_ap_saxpy` are renamed.
5. Renames the two crate folders and any file whose name holds the old
   name.
6. Skips `target/`, `.git/`, hidden folders other than `.cargo/` and
   `.vscode/`, and the project's records: `docs/design/` and
   `.claude/handoff/` keep the old name, like commit history.
7. Deletes `target/` (old build output has the old name baked in), runs
   `cargo fmt --all`, then `cargo check --workspace --all-targets`.
8. Prints what changed and, when the project folder still has the old name
   or a git remote exists, the commands to rename those itself (the folder
   cannot be renamed from inside, and the GitHub repository is never
   touched).

## Changes after review

- One-word old names: the hyphenated and snake forms are the same word, so
  the replacement depends on context (followed by `_` or `::` means code,
  which gets the snake form). Every form refuses a match next to any
  letter, so `GameState` and `gameOver` are left alone.
- The replacement lives in `Rename-ProjectText` in the shared name rules,
  and the selftest checks it directly on a table of cases (fast, no build).
- Fixed folder and file names (`src`, `lib`, `build`, `data`, `scripts` and
  the rest) are reserved, so renaming away from one cannot rename that
  folder everywhere.
- Every change is worked out first; collisions and folders an editor holds
  open are found before anything is written; a failure part-way puts back
  what was already changed.
- `git status` failing, or no git repository, refuses the rename without
  `-Force`. The undo line is `git checkout . ; git clean -fd crates`.
- Only `target/`, `.git/`, `.claude/`, `docs/design/`, `Cargo.lock` and the
  two scripts are skipped; other hidden folders (such as `.github/`) are
  renamed too. Cargo rewrites `Cargo.lock` during the build check.
- The current name is the `X` of the one `crates/X-core` that has
  `crates/X` beside it, so names ending in `-core` work.
- Formatting runs `just fmt` (both languages).

## Non-goals

- Renaming the project folder or the GitHub repository.
- Rewriting design or handoff notes, or git history.

## Known limit

When the old name is a single common word (`game`), every whole-word
`game` in the project's files is renamed too. The command lists the changed
files and the git check makes the result easy to review with `git diff`.
The manual says so.

## Approaches

- **Chosen:** a script shipped in every project, sharing the name rules
  with the generator.
- Rejected: regenerating from the original source and copying the user's
  work across. A generated project carries no link back to where it came
  from, and work done since would be at risk.
- Rejected: plain find-and-replace. It corrupts names that start with the
  old name (`my-app` becomes `my-appp`).

## Build steps

1. Move the name rules and text-file list out of `new-project.ps1` into
   `template/scripts/project-name.ps1`; the generator dot-sources it.
2. Add `template/scripts/rename-app.ps1` and the `rename-app` recipe.
3. Manual: the recipe in the daily-commands table and a short "Renaming
   the project" part.
4. Selftest: generate the project as `my-ap`; check that a rename with
   uncommitted changes is refused; rename with `-Force` to
   `selftest-app2`; check no whole `my-ap`, `my_ap` or `My Ap` is left
   and the guide's `my-app` is intact; then run every existing check on
   the renamed project.
