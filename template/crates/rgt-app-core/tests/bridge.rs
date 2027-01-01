//! Every Goose function gives exactly the same answer as its plain-Rust twin
//! in `reference`, on fixed inputs. (Random inputs are in `properties.rs`.)

use rgt_app_core::{Summary, Totals, reference, testing::with_goose};

/// Floats compared bit for bit: neither compiler reorders float math.
fn bits(xs: &[f64]) -> Vec<u64> {
    xs.iter().map(|x| x.to_bits()).collect()
}

/// A packed struct's fields, read by value (references to them are not allowed).
fn summary_bits(s: Summary) -> (u32, u64, u64, u64) {
    let (count, min, max, mean) = (s.count, s.min, s.max, s.mean);
    (count, min.to_bits(), max.to_bits(), mean.to_bits())
}

fn totals_bits(t: Totals) -> (u64, u64) {
    let (count, sum) = (t.count, t.sum);
    (count, sum.to_bits())
}

fn ramp(n: u32) -> Vec<f64> {
    (0..n).map(|i| f64::from(i) * 0.25 - 3.0).collect()
}

#[test]
fn prime_counts_match_trial_division() {
    // Independent of the indexing shared by the two sieves.
    with_goose(|goose| {
        let mut count = 0;
        for n in 0..=512u32 {
            if n >= 2 && (2..=n.isqrt()).all(|d| !n.is_multiple_of(d)) {
                count += 1;
            }
            assert_eq!(goose.count_primes(n), count, "Goose n = {n}");
            assert_eq!(reference::count_primes(n), count, "Rust n = {n}");
        }
    });
}

#[test]
fn count_primes_matches_reference() {
    with_goose(|goose| {
        for n in [262_143, 262_144, 262_145, 262_146, 524_287, 524_289] {
            assert_eq!(goose.count_primes(n), reference::count_primes(n), "n = {n}");
        }
        for (n, count) in [(1_000_000, 78_498), (10_000_000, 664_579)] {
            assert_eq!(goose.count_primes(n), count, "Goose n = {n}");
            assert_eq!(reference::count_primes(n), count, "Rust n = {n}");
        }
    });
}

#[test]
fn saxpy_matches_reference() {
    with_goose(|goose| {
        let x = ramp(1000);
        let mut from_goose = vec![1.5; 1000];
        let mut from_rust = from_goose.clone();
        goose.saxpy(&mut from_goose, &x, -0.75);
        reference::saxpy(&mut from_rust, &x, -0.75);
        assert_eq!(bits(&from_goose), bits(&from_rust));
    });
}

#[test]
fn summary_matches_reference() {
    with_goose(|goose| {
        let s = goose.summary(&[3.0, -1.5, 4.5]).expect("not empty");
        assert_eq!(
            summary_bits(s),
            (3, (-1.5f64).to_bits(), 4.5f64.to_bits(), 2.0f64.to_bits())
        );
        let xs = ramp(10_001);
        let (g, r) = (
            goose.summary(&xs).expect("not empty"),
            reference::summary(&xs).expect("not empty"),
        );
        assert_eq!(summary_bits(g), summary_bits(r));
    });
}

#[test]
fn accumulate_keeps_state_between_calls() {
    with_goose(|goose| {
        let mut totals = Totals::default();
        goose.accumulate(&mut totals, &[3.0, -1.5, 4.5]);
        goose.accumulate(&mut totals, &[3.0, -1.5, 4.5]);
        assert_eq!(totals_bits(totals), (6, 12.0f64.to_bits()));

        let (mut from_goose, mut from_rust) = (totals, totals);
        let xs = ramp(10_001);
        goose.accumulate(&mut from_goose, &xs);
        reference::accumulate(&mut from_rust, &xs);
        assert_eq!(totals_bits(from_goose), totals_bits(from_rust));
    });
}

#[test]
fn version_comes_back_as_a_string() {
    with_goose(|goose| assert_eq!(goose.version(), "rgt-app kernels 0.1.0"));
}
