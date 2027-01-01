//! Goose and Rust agree on thousands of random inputs, including empty
//! inputs, NaN, infinities, subnormals and extreme values.
//!
//! Floats are compared bit for bit, which is valid because neither compiler
//! reorders float math. The one exception is NaN: IEEE does not fix which NaN
//! bit pattern an operation returns, and a compiler may legally swap the
//! operands of `a * x`, so any NaN matches any NaN.
//!
//! A failure prints the smallest input that still fails.

use proptest::collection::vec;
use proptest::prelude::*;
use proptest::test_runner::{Config, TestRunner};
use rgt_app_core::{Summary, Totals, reference, testing::with_goose};

/// Same value: identical bits, or both NaN.
fn same(a: f64, b: f64) -> bool {
    a.to_bits() == b.to_bits() || (a.is_nan() && b.is_nan())
}

fn same_summary(a: Summary, b: Summary) -> bool {
    let (ac, amin, amax, amean) = (a.count, a.min, a.max, a.mean);
    let (bc, bmin, bmax, bmean) = (b.count, b.min, b.max, b.mean);
    ac == bc && same(amin, bmin) && same(amax, bmax) && same(amean, bmean)
}

fn same_totals(a: Totals, b: Totals) -> bool {
    let (ac, asum, bc, bsum) = (a.count, a.sum, b.count, b.sum);
    ac == bc && same(asum, bsum)
}

/// `cases` random inputs, or `PROPTEST_CASES` of them when that is set.
fn runner(cases: u32) -> TestRunner {
    let cases = std::env::var("PROPTEST_CASES")
        .ok()
        .and_then(|n| n.parse().ok())
        .unwrap_or(cases);
    TestRunner::new(Config {
        cases,
        failure_persistence: None,
        ..Config::default()
    })
}

/// Any f64 at all: normal, subnormal, zero, infinite or NaN.
fn any_f64() -> impl Strategy<Value = f64> {
    proptest::num::f64::ANY
}

#[test]
fn saxpy_agrees() {
    let inputs = (0..512usize).prop_flat_map(|n| (vec(any_f64(), n), vec(any_f64(), n), any_f64()));
    with_goose(|goose| {
        runner(2000)
            .run(&inputs, |(y, x, a)| {
                let (mut from_goose, mut from_rust) = (y.clone(), y);
                goose.saxpy(&mut from_goose, &x, a);
                reference::saxpy(&mut from_rust, &x, a);
                let agree = from_goose.iter().zip(&from_rust).all(|(&g, &r)| same(g, r));
                prop_assert!(agree, "goose {from_goose:?} vs rust {from_rust:?}");
                Ok(())
            })
            .unwrap();
    });
}

#[test]
fn summary_agrees() {
    with_goose(|goose| {
        runner(2000)
            .run(&vec(any_f64(), 0..512), |xs| {
                match (goose.summary(&xs), reference::summary(&xs)) {
                    (None, None) => prop_assert!(xs.is_empty()),
                    (Some(g), Some(r)) => {
                        prop_assert!(same_summary(g, r), "goose {g:?} vs rust {r:?}")
                    }
                    (g, r) => prop_assert!(false, "goose {g:?} vs rust {r:?}"),
                }
                Ok(())
            })
            .unwrap();
    });
}

#[test]
fn count_primes_agrees() {
    with_goose(|goose| {
        runner(100)
            .run(&(0u32..2_000_000), |n| {
                prop_assert_eq!(goose.count_primes(n), reference::count_primes(n));
                Ok(())
            })
            .unwrap();
    });
}

#[test]
fn accumulate_agrees() {
    // Any starting totals, including a count about to wrap and a NaN sum.
    let inputs = (any::<u64>(), any_f64(), vec(any_f64(), 0..512));
    with_goose(|goose| {
        runner(2000)
            .run(&inputs, |(count, sum, xs)| {
                let start = Totals { count, sum };
                let (mut from_goose, mut from_rust) = (start, start);
                goose.accumulate(&mut from_goose, &xs);
                reference::accumulate(&mut from_rust, &xs);
                prop_assert!(
                    same_totals(from_goose, from_rust),
                    "goose {from_goose:?} vs rust {from_rust:?}"
                );
                Ok(())
            })
            .unwrap();
    });
}
