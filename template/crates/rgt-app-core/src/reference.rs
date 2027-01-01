//! Plain-Rust versions of every Goose function.
//!
//! They exist to check Goose (the tests compare results bit for bit) and to
//! race it (the benchmarks). Each one repeats its Goose twin's algorithm
//! exactly, down to the order of float operations. Unsigned math uses
//! `wrapping_*` because Goose's unsigned math always wraps, while Rust's
//! panics on overflow in debug builds.

use crate::{Summary, Totals};

/// Odd numbers sieved at a time, one byte each.
const BLOCK: usize = 131_072;

/// Running totals kept by the float sums, one per lane.
const LANES: usize = 8;

/// How many primes are at most `n` (a segmented sieve of Eratosthenes).
/// Slot k stands for the odd number 2*k + 1.
pub fn count_primes(n: u32) -> u64 {
    if n < 2 {
        return 0;
    }
    let n = n as usize;
    let slots = n.div_ceil(2);

    let mut small = vec![1u8; n.isqrt().div_ceil(2)];
    let mut primes = Vec::new();
    for k in 1..small.len() {
        if small[k] == 1 {
            let p = 2 * k + 1;
            let first = p * p / 2;
            primes.push((p, first));
            for slot in small.iter_mut().skip(first).step_by(p) {
                *slot = 0;
            }
        }
    }

    // Slot 0 is the number 1, which is not prime; counting it stands in for 2.
    let mut count = 0;
    let mut flags = vec![1u8; BLOCK.min(slots)];
    for start in (0..slots).step_by(BLOCK) {
        let flags = &mut flags[..BLOCK.min(slots - start)];
        flags.fill(1);
        for (p, next) in &mut primes {
            let mut j = *next - start;
            while j < flags.len() {
                flags[j] = 0;
                j += *p;
            }
            *next = start + j;
        }
        count += flags.iter().map(|&f| u64::from(f)).sum::<u64>();
    }
    count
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

/// Adds the last few values to their lanes, then the lanes together in order.
fn finish_sum(mut lanes: [f64; LANES], rest: &[f64]) -> f64 {
    for (lane, x) in lanes.iter_mut().zip(rest) {
        *lane += x;
    }
    lanes.iter().fold(0.0, |total, lane| total + lane)
}

/// The sum of `xs`: value `i` goes to lane `i % LANES`.
fn sum(xs: &[f64]) -> f64 {
    let mut lanes = [0.0; LANES];
    let (whole, rest) = xs.as_chunks::<LANES>();
    for chunk in whole {
        for (lane, x) in lanes.iter_mut().zip(chunk) {
            *lane += x;
        }
    }
    finish_sum(lanes, rest)
}

/// Count, min, max and mean of `xs`, or `None` when it is empty. `min` and
/// `max` start at the first value and use plain `<`/`>`.
///
/// # Panics
///
/// If `xs` has more than `u32::MAX` elements.
pub fn summary(xs: &[f64]) -> Option<Summary> {
    let first = *xs.first()?;
    let count = u32::try_from(xs.len()).expect("summary: more than u32::MAX values");
    let (mut low, mut high, mut lanes) = ([first; LANES], [first; LANES], [0.0; LANES]);
    let (whole, rest) = xs.as_chunks::<LANES>();
    for chunk in whole {
        for k in 0..LANES {
            let x = chunk[k];
            low[k] = if x < low[k] { x } else { low[k] };
            high[k] = if x > high[k] { x } else { high[k] };
            lanes[k] += x;
        }
    }
    let least = |least: f64, &x: &f64| if x < least { x } else { least };
    let most = |most: f64, &x: &f64| if x > most { x } else { most };
    Some(Summary {
        count,
        min: low.iter().chain(rest).fold(low[0], least),
        max: high.iter().chain(rest).fold(high[0], most),
        mean: finish_sum(lanes, rest) / f64::from(count),
    })
}

/// Adds the sum of `xs` to `totals`; the count wraps.
pub fn accumulate(totals: &mut Totals, xs: &[f64]) {
    // Fields of a packed struct are read and written by value.
    totals.sum += sum(xs);
    let added = u64::try_from(xs.len()).expect("a slice length fits in u64");
    totals.count = totals.count.wrapping_add(added);
}
