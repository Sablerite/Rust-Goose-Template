# Rgt App

A Rust program that runs its speed- and memory-critical parts in
[Goose](https://github.com/aardappel/goose), a memory-safe systems language
that compiles to C. Rust is the main program; the Goose code is compiled on
every build and called through a safe Rust API that enforces Goose's rules
(one thread, one runtime, inputs checked before Goose sees them).

## Quick start

```powershell
just doctor     # check the tools
just build      # the first build takes a minute or two
just run
just test
just            # every command
```

Before committing, run `just ci`: it lints both languages, runs every test
in debug and release builds, and audits the dependencies.

## Where things are

The Goose code is in `crates/rgt-app-core/goose/`, the safe Rust API over
it in `crates/rgt-app-core/src/lib.rs`, and the program in
`crates/rgt-app/`. The [manual](docs/MANUAL.md) shows the full layout, how
the two languages meet, how to add a Goose function, the safety and speed
rules, and a command reference. [The conventions guide](docs/CONVENTIONS.md)
covers where new files go, how to name them, and how the parts connect.

## Requirements

Rust (the version in `rust-toolchain.toml`), Goose (see `.goose-version`),
LLVM for libclang and clang-cl (`winget install LLVM.LLVM`), Visual
Studio's C++ build tools, `just`, `cargo-nextest` and `cargo-deny`.
`just doctor` checks all of them.
