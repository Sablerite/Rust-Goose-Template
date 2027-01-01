//! Goose vs Rust micro-benchmarks (`just bench`).
//!
//! Each pair runs the same function on the same data: once through the Goose
//! bridge and once as the plain-Rust twin. Every Goose benchmark starts its
//! own runtime and measures on that same thread (`bench_local`), as the
//! runtime requires.
//!
//! Each float benchmark runs at two sizes: 10,000 values fit in the CPU's
//! cache and show the speed of the code; 1,000,000 mostly show the speed of
//! the memory.

use divan::{Bencher, black_box};
use rgt_app_core::{Goose, Totals, reference};

const PRIMES_UP_TO: [u32; 2] = [5_000_000, 200_000_000];
const LENGTHS: [u32; 2] = [10_000, 1_000_000];

fn main() {
    divan::main();
}

fn goose() -> Goose {
    Goose::start().expect("one benchmark at a time")
}

fn ramp(n: u32) -> Vec<f64> {
    (0..n).map(|i| f64::from(i % 1000) * 0.001).collect()
}

#[divan::bench_group(max_time = 2)]
mod count_primes {
    use super::*;

    #[divan::bench(args = PRIMES_UP_TO)]
    fn goose(bencher: Bencher, n: u32) {
        let g = super::goose();
        bencher.bench_local(|| g.count_primes(black_box(n)));
    }

    #[divan::bench(args = PRIMES_UP_TO)]
    fn rust(bencher: Bencher, n: u32) {
        bencher.bench_local(|| reference::count_primes(black_box(n)));
    }
}

mod saxpy {
    use super::*;

    #[divan::bench(args = LENGTHS)]
    fn goose(bencher: Bencher, n: u32) {
        let (g, x, mut y) = (super::goose(), ramp(n), ramp(n));
        bencher.bench_local(|| g.saxpy(black_box(&mut y), black_box(&x), 0.5));
    }

    #[divan::bench(args = LENGTHS)]
    fn rust(bencher: Bencher, n: u32) {
        let (x, mut y) = (ramp(n), ramp(n));
        bencher.bench_local(|| reference::saxpy(black_box(&mut y), black_box(&x), 0.5));
    }
}

mod summary {
    use super::*;

    #[divan::bench(args = LENGTHS)]
    fn goose(bencher: Bencher, n: u32) {
        let (g, xs) = (super::goose(), ramp(n));
        bencher.bench_local(|| g.summary(black_box(&xs)));
    }

    #[divan::bench(args = LENGTHS)]
    fn rust(bencher: Bencher, n: u32) {
        let xs = ramp(n);
        bencher.bench_local(|| reference::summary(black_box(&xs)));
    }
}

mod accumulate {
    use super::*;

    #[divan::bench(args = LENGTHS)]
    fn goose(bencher: Bencher, n: u32) {
        let (g, xs, mut t) = (super::goose(), ramp(n), Totals::default());
        bencher.bench_local(|| g.accumulate(black_box(&mut t), black_box(&xs)));
    }

    #[divan::bench(args = LENGTHS)]
    fn rust(bencher: Bencher, n: u32) {
        let (xs, mut t) = (ramp(n), Totals::default());
        bencher.bench_local(|| reference::accumulate(black_box(&mut t), black_box(&xs)));
    }
}
