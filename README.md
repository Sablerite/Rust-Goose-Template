# Rust project template

One command creates a small, plain Rust project. Everything else is an add-on,
put in only when the project needs it, on the first day or any day after.

```powershell
rgnew my-app
```

A menu shows what the project can start with. Up and Down move, Enter takes the
highlighted one, Space ticks several, and Esc cancels. Then `cd my-app` and
`cargo run`.

## Set up a PC

Run this once, in this folder. It installs Rust, the C++ build tools and Git if
they are missing, and adds the `rgnew` command. The words at the end add the
tools for those add-ons, and can be left out.

```powershell
powershell -ExecutionPolicy Bypass -File setup.ps1 goose android
```

Run it again after moving this folder.

## Add to a project later

Run `rgnew` in the project's folder, or `rgnew my-app` next to it. The same menu
offers what the project does not have yet.

Naming the add-ons skips the menu, as in `rgnew my-game game goose`, or
`rgnew -Add goose` in the project's folder.

It never overwrites existing code. If `src/main.rs` has been edited, the
add-on's version is saved next to it to merge by hand.

## Add-ons

| Name | What it adds |
| --- | --- |
| `game` | A window, keyboard and mouse input, a steady game loop and GPU drawing, as a starting point for an engine. Built on `winit` and `wgpu`. |
| `desktop` | A window with buttons, text and other controls, built on `egui`. |
| `android` | An Android app with its screens in Kotlin and the work behind them in Rust. |
| `goose` | Functions written in [Goose](https://github.com/aardappel/goose) for heavy number work, called from Rust like any other method. |

**Game.** `src/game.rs` is the game, `src/gfx.rs` draws, `src/input.rs` reads the
player, and `src/main.rs` ties them together. In a debug build, saving
`src/rect.wgsl` reloads the shader while the game runs. If it has a mistake, the
background turns red, the terminal shows the file, the line and the reason, and
the last working version keeps drawing.

**Android.** A function marked `#[uniffi::export]` in `src/lib.rs` can be called
from Kotlin. The screens start in `MainActivity.kt`. `android\run.ps1` builds the
app and opens it on the connected phone or emulator. Android Studio can open the
`android` folder too. Before publishing, change the `applicationId` in
`android/app/build.gradle.kts`.

**Goose.** An `export fn` in `goose/lib.goose` becomes a Rust method on the next
build, with nothing else to write. A failed check in Goose becomes a Rust panic
with a message, except inside parallel loops, where it still ends the program.
Goose is not always faster than Rust, and for the included example the two tie.
`cargo run --release --example speed` measures both, so a function moves to
Goose only when that pays off.

## Making a new add-on

An add-on is a folder in `addons`, and the folder's name is the add-on's name. Its
files are copied into the project, with `rgt-app` replaced by the project's name.
Four optional files are instructions instead:

- `about.txt`: what the menu says about it, in one line
- `dependencies.txt`: one `cargo add` per line
- `Cargo.toml`: lines added to the end of the project's own
- `after.ps1`: a script that runs in the project at the end

`pwsh scripts\selftest.ps1` creates, builds, tests and runs projects with every
add-on. It opens a few windows for a moment.
