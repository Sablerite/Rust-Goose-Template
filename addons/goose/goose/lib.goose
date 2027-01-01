// The Goose side of the program. Every `export fn` in this file becomes a
// method on `goose::Goose` in Rust, on the next build:
//
//   export fn add(a: i64, b: i64) -> i64     goose.add(1, 2)
//   x: const f64[:]   y: f64[:]               &[f64]   &mut [f64]
//   s: const Stats&   s: Stats&               &Stats   &mut Stats
//   -> Stats          -> const u8[:]          Stats    Vec<u8>
//
// Stats is any struct of plain numbers; Rust finds it as `goose::Stats`.
// Longer code can go in other .goose files next to this one.
//
// A failed check or assert in Goose becomes a Rust panic with Goose's message.
// The runtime restarts, so Goose globals go back to their starting values. Two
// kinds of failure still end the program: one inside a `par for` or a thread,
// and running out of stack or memory.
//
// Start in Rust, and move a loop here only when examples/speed.rs says it is
// faster; for the function below the two tie. Pass whole slices, because a call
// into Goose cannot be inlined. `simd fn` picks the widest instructions of the
// CPU it runs on, while Rust builds for the oldest supported CPU unless told
// otherwise. In either language, sum floats in several running totals, as
// below, because a single total adds one value at a time.

let LANES = 8;

/// The sum of x[i] * y[i].
checkfree simd fn dot_lanes(x: const f64[:], y: const f64[:]) -> f64 {
    assert(x.len == y.len);
    var lanes: f64[LANES] = [0.0; LANES];
    var a = x;
    var b = y;
    while a.len >= LANES && b.len >= LANES {
        for k in LANES { lanes[k] += a[k] * b[k]; }
        a = a[LANES..];
        b = b[LANES..];
    }
    var total = 0.0;
    for i in a.len { if i < b.len { total += a[i] * b[i]; } }
    for lane in lanes { total += lane; }
    return total
}

export fn dot(x: const f64[:], y: const f64[:]) -> f64 { return dot_lanes(x, y) }
