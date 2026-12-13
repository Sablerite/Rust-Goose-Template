//! Plain-Rust versions of every Goose function.
//!
//! They exist to check Goose (the tests compare results bit for bit) and to
//! race it (the benchmarks). Each one repeats its Goose twin's algorithm
//! exactly, down to the order of float operations. Unsigned math uses
//! `wrapping_*` because Goose's unsigned math always wraps, while Rust's
//! panics on overflow in debug builds.

use crate::{Summary, Totals};

/// How many primes are at most `n` (a sieve of Eratosthenes).
pub fn count_primes(n: u32) -> u64 {
    if n < 2 {
        return 0;
    }
    let n = n as usize;
    let mut flags = vec![1u8; n + 1];
    flags[0] = 0;
    flags[1] = 0;
    let mut i = 2;
    while i * i <= n {
        if flags[i] == 1 {
            let mut j = i * i;
            while j <= n {
                flags[j] = 0;
                j += i;
            }
        }
        i += 1;
    }
    flags.iter().map(|&f| u64::from(f)).sum()
}

/// `y[i] += a * x[i]` for every `i`.
///
/// # Panics
///
/// If `y` and `x` have different lengths.
pub fn saxpy(y: &mut [f64], x: &[f64], a: f64) {
    assert!(
        y.len() == x.len(),
        "saxpy: y has {} elements but x has {}",
        y.len(),
        x.len()
    );
    for (yi, &xi) in y.iter_mut().zip(x) {
        *yi += a * xi;
    }
}

/// Count, min, max and mean of `xs`, or `None` when it is empty. `min` and
/// `max` start at the first value and use plain `<`/`>`; the sum runs left to
/// right.
///
/// # Panics
///
/// If `xs` has more than `u32::MAX` elements.
pub fn summary(xs: &[f64]) -> Option<Summary> {
    let first = *xs.first()?;
    let count = u32::try_from(xs.len()).expect("summary: more than u32::MAX values");
    let (mut min, mut max, mut total) = (first, first, 0.0);
    for &x in xs {
        if x < min {
            min = x;
        }
        if x > max {
            max = x;
        }
        total += x;
    }
    #[allow(clippy::cast_precision_loss)] // the same i64 -> f64 conversion Goose does
    let mean = total / xs.len() as f64;
    Some(Summary {
        count,
        min,
        max,
        mean,
    })
}

/// Adds every value in `xs` to `totals`, left to right; the count wraps.
pub fn accumulate(totals: &mut Totals, xs: &[f64]) {
    // Fields of a packed struct are read and written by value.
    let mut sum = totals.sum;
    for &x in xs {
        sum += x;
    }
    totals.sum = sum;
    let added = u64::try_from(xs.len()).expect("a slice length fits in u64");
    totals.count = totals.count.wrapping_add(added);
}
