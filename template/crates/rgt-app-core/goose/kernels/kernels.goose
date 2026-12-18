// The Goose code, written in Goose. Rust reaches it through
// ../bridge/lib.goose, which exports each function under a C name. Every
// function has a plain-Rust twin in src/reference.rs, and the tests check
// that both give the same answer, bit for bit.
//
// These are examples, one per way of passing data between Rust and Goose.
// Replace them with the project's own code.
namespace kernels;

/// How many primes are at most `n` (a sieve of Eratosthenes).
///
/// The sieve is a growable array, which Goose keeps on a data stack and
/// frees on return. Rust caps `n` so the array always fits (MAX_PRIMES_N).
fn count_primes(n: i64) -> i64 {
    guard n >= 2 else { return 0; }
    var flags: u8[>..] = [];
    // Slot k represents 2*k + 1. Skip 1 and count 2 separately.
    flags.resize((n + 1) >> 1, 1);
    flags[0] = 0;
    var i: i64 = 3;
    while i * i <= n {
        if flags[i >> 1] == 1 {
            // Consecutive odd multiples differ by 2*i, or i slots.
            var j = (i * i) >> 1;
            while j < flags.len { flags[j] = 0; j += i; }
        }
        i += 2;
    }
    var count: i64 = 1;
    for f in flags { count += f; }
    return count
}

/// `y[i] += a * x[i]` for every `i`. Both slices must have the same length.
fn saxpy(y: f64[:], x: const f64[:], a: f64) {
    // The length check also lets the compiler drop every bounds check below.
    assert(y.len == x.len);
    for i in y.len { y[i] += a * x[i]; }
}

/// Count, smallest, largest and mean of a non-empty series.
///
/// Goose packs structs to one byte, so this is 28 bytes (4 + 3 * 8), where
/// a normal C struct would be 32. The Rust side sees the same packed layout.
struct Summary { count: u32, min: f64, max: f64, mean: f64 }

/// Count, min, max and mean of `xs`, which must not be empty.
///
/// `min` and `max` start at the first value and use plain `<` and `>`, so a
/// NaN never replaces a number (and a leading NaN stays). The sum runs left
/// to right, which the Rust twin repeats exactly.
fn summary(xs: const f64[:]) -> Summary {
    assert(xs.len > 0);
    var s = Summary { count: xs.len as! u32, min: xs[0], max: xs[0], mean: 0.0 };
    var total = 0.0;
    for x in xs {
        if x < s.min { s.min = x; }
        if x > s.max { s.max = x; }
        total += x;
    }
    s.mean = total / xs.len;
    return s
}

/// Running totals that Rust owns and keeps between calls.
struct Totals { count: u64, sum: f64 }

/// Adds every value in `xs` to `t`, in place. Nothing here can fail: the
/// count wraps (unsigned math always does) and the sum is a float.
fn accumulate(t: Totals&, xs: const f64[:]) {
    for x in xs { t.sum += x; }
    t.count += xs.len as u64;
}
