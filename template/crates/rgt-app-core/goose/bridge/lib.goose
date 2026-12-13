// The C boundary between Rust and Goose. Only `export fn`s belong here;
// the Goose code itself lives in ../kernels/. The build script compiles this
// file (and everything it imports) into one C file plus a header, and the
// Rust declarations are generated from that header on every build.
//
// Each export's C name starts with the project name, so it cannot clash
// with another C library linked into the same program. Each export below
// shows one way of passing data; docs/MANUAL.md, "Type mapping", lists
// every type that may cross.
import kernels from "../kernels";

// Numbers in, a number back: plain C values, copied both ways.
export "rgt_app_count_primes" fn count_primes(n: i64) -> i64 {
    return kernels::count_primes(n)
}

// Buffers Rust owns: Goose writes into `y` and only reads `x`. A slice
// arrives as a pointer and a length; nothing is copied.
export "rgt_app_saxpy" fn saxpy(y: f64[:], x: const f64[:], a: f64) {
    kernels::saxpy(y, x, a);
}

// A struct back by value: Goose builds it, C returns a copy.
export "rgt_app_summary" fn summary(xs: const f64[:]) -> kernels::Summary {
    return kernels::summary(xs)
}

// A struct Rust owns, passed by reference: Goose reads and updates it in
// place, so state can live in Rust between calls.
export "rgt_app_accumulate" fn accumulate(t: kernels::Totals&, xs: const f64[:]) {
    kernels::accumulate(t, xs);
}

// Text back: the bytes stay in Goose memory, borrowed until the next Goose
// call, so Rust copies them right away.
export "rgt_app_version" fn version() -> const u8[:] {
    return "rgt-app kernels 0.1.0"
}
