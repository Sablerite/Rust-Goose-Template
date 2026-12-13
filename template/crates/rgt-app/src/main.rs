//! Rgt App: the Rust program. The hot paths run in Goose, through the safe
//! API in `rgt-app-core`.

use std::process::ExitCode;

use rgt_app_core::{Goose, Totals};

fn main() -> ExitCode {
    let goose = match Goose::start() {
        Ok(goose) => goose,
        Err(e) => {
            eprintln!("error: {e}");
            return ExitCode::FAILURE;
        }
    };
    println!("{}", goose.version());
    println!("primes up to 1,000,000: {}", goose.count_primes(1_000_000));

    let x: Vec<f64> = (0..1_000_000)
        .map(|i| f64::from(i % 1000) * 0.001)
        .collect();
    let mut y = vec![1.0; x.len()];
    goose.saxpy(&mut y, &x, 0.5);
    let summary = goose.summary(&y).expect("y is not empty");
    let (count, min, max, mean) = (summary.count, summary.min, summary.max, summary.mean);
    println!("saxpy over {count} values: min {min}, max {max}, mean {mean:.6}");

    let mut totals = Totals::default();
    for chunk in y.chunks(250_000) {
        goose.accumulate(&mut totals, chunk);
    }
    let (count, sum) = (totals.count, totals.sum);
    println!("running totals over {count} values: sum {sum:.3}");
    ExitCode::SUCCESS
}
