//! Is Goose faster here? Run it with `cargo run --release --example speed`,
//! and put your own function in place of `dot`.

use std::hint::black_box;
use std::time::{Duration, Instant};

fn dot(x: &[f64], y: &[f64]) -> f64 {
    let mut lanes = [0.0; 8];
    let (a, b) = (x.chunks_exact(8), y.chunks_exact(8));
    let rest = a.remainder().iter().zip(b.remainder());
    let rest: f64 = rest.map(|(a, b)| a * b).sum();
    for (a, b) in a.zip(b) {
        for k in 0..8 {
            lanes[k] += a[k] * b[k];
        }
    }
    rest + lanes.iter().sum::<f64>()
}

fn fastest(repeat: u32, mut work: impl FnMut() -> f64) -> Duration {
    let time = |_| {
        let start = Instant::now();
        for _ in 0..repeat {
            black_box(work());
        }
        start.elapsed() / repeat
    };
    (0..100).map(time).min().unwrap()
}

fn main() {
    let goose = goose::Goose::start();
    for len in [100, 10_000, 100_000_u32] {
        let x: Vec<f64> = (0..len).map(f64::from).collect();
        let y = x.clone();
        let rust = fastest(1_000_000 / len, || dot(black_box(&x), black_box(&y)));
        let goose = fastest(1_000_000 / len, || goose.dot(black_box(&x), black_box(&y)));
        println!("{len:>7} numbers: Rust {rust:>9.1?}, Goose {goose:>9.1?}");
    }
}
