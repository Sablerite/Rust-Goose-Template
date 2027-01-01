// The Goose code, written in Goose. Rust reaches it through
// ../bridge/lib.goose, which exports each function under a C name. Every
// function has a plain-Rust twin in src/reference.rs, and the tests check
// that both give the same answer, bit for bit.
//
// These are examples, one per way of passing data between Rust and Goose.
// Replace them with the project's own code.
//
// `simd fn` builds a function once per CPU level (SSE2, AVX2, AVX-512) and
// picks the widest one at run time; the result never depends on which.
// `checkfree fn` makes a bounds check left inside a compile error.
namespace kernels;

import std;

/// Odd numbers sieved at a time, one byte each: small enough to stay in the
/// CPU's fastest caches, so the time per number barely grows with `n`.
let BLOCK = 131_072;

/// How many of `flags` are 1.
checkfree simd fn count_ones(flags: const u8[:]) -> i64 {
    var count = 0;
    for f in flags { count += f; }
    return count
}

/// How many primes are at most `n` (a segmented sieve of Eratosthenes).
///
/// Slot k stands for the odd number 2*k + 1. One block of slots is sieved,
/// counted and reused for the next, so memory stays below 1 MiB for any `n`
/// Rust can pass. The growable arrays live on Goose data stacks and are
/// freed on return.
fn count_primes(n: i64) -> i64 {
    guard n >= 2 else { return 0; }
    let slots = (n + 1) >> 1;
    let root = isqrt(n);

    // The odd primes up to the square root, and the next slot each one marks.
    var small: u8[>..] = [];
    small.resize((root + 1) >> 1, 1);
    var primes: i64[>..] = [];
    var next:   i64[>..] = [];
    for k in 1..small.len {
        if small[k] == 1 {
            let p = 2 * k + 1;
            var j = (p * p) >> 1;
            primes.push(p);
            next.push(j);
            while j < small.len { small[j] = 0; j += p; }
        }
    }

    // Slot 0 is the number 1, which is not prime; counting it stands in for 2.
    var count = 0;
    var start = 0;
    var flags: u8[>..] = [];
    while start < slots {
        flags.clear();
        flags.resize(min(BLOCK, slots - start), 1);
        for i in primes.len {
            let p = primes[i];
            var j = next[i] - start;
            // `0 <= j` always holds; saying so drops the bounds check.
            while 0 <= j && j < flags.len { flags[j] = 0; j += p; }
            next[i] = start + j;
        }
        count += count_ones(flags);
        start += BLOCK;
    }
    return count
}

/// `y[i] += a * x[i]` for every `i`. Both slices must have the same length.
checkfree simd fn saxpy(y: f64[:], x: const f64[:], a: f64) {
    // This one check also proves every index in the loop.
    assert(y.len == x.len);
    for i in y.len { y[i] += a * x[i]; }
}

/// Float sums keep this many running totals, one per lane, and add them up at
/// the end. One total would force the additions to happen one after another.
let LANES = 8;

/// Adds the last few values (fewer than LANES) to their lanes, then the lanes
/// together in order.
checkfree fn finish_sum(lanes: f64[LANES]&, rest: const f64[:]) -> f64 {
    for k in LANES { if k < rest.len { lanes[k] += rest[k]; } }
    var total = 0.0;
    for lane in lanes { total += lane; }
    return total
}

/// The sum of `xs`: value `i` goes to lane `i % LANES`, then the lanes are
/// added in order. The Rust twin adds in the same order, so the bits match.
checkfree simd fn sum(xs: const f64[:]) -> f64 {
    var lanes: f64[LANES] = [0.0; LANES];
    var rest = xs;
    while rest.len >= LANES {
        for k in LANES { lanes[k] += rest[k]; }
        rest = rest[LANES..];
    }
    return finish_sum(lanes, rest)
}

/// Count, smallest, largest and mean of a non-empty series.
///
/// Goose packs structs to one byte, so this is 28 bytes (4 + 3 * 8), where
/// a normal C struct would be 32. The Rust side sees the same packed layout.
struct Summary { count: u32, min: f64, max: f64, mean: f64 }

/// Count, min, max and mean of `xs`, which must not be empty.
///
/// `min` and `max` start at the first value and use plain `<` and `>`, so a
/// NaN never replaces a number (and a leading NaN stays).
checkfree simd fn summary(xs: const f64[:]) -> Summary {
    assert(xs.len > 0);
    var low:   f64[LANES] = [xs[0]; LANES];
    var high:  f64[LANES] = [xs[0]; LANES];
    var lanes: f64[LANES] = [0.0; LANES];
    var rest = xs;
    while rest.len >= LANES {
        for k in LANES {
            let x = rest[k];
            low[k] = if x < low[k] { x } else { low[k] };
            high[k] = if x > high[k] { x } else { high[k] };
            lanes[k] += x;
        }
        rest = rest[LANES..];
    }
    var s = Summary { count: xs.len as! u32, min: low[0], max: high[0], mean: 0.0 };
    for x in low { if x < s.min { s.min = x; } }
    for x in high { if x > s.max { s.max = x; } }
    for x in rest {
        if x < s.min { s.min = x; }
        if x > s.max { s.max = x; }
    }
    s.mean = finish_sum(lanes, rest) / xs.len;
    return s
}

/// Running totals that Rust owns and keeps between calls.
struct Totals { count: u64, sum: f64 }

/// Adds every value in `xs` to `t`, in place. Nothing here can fail: the
/// count wraps (unsigned math always does) and the sum is a float.
fn accumulate(t: Totals&, xs: const f64[:]) {
    t.sum += sum(xs);
    t.count += xs.len as u64;
}
