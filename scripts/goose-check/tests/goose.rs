use std::panic::{AssertUnwindSafe, catch_unwind};
use std::process::Command;

use goose::{Goose, Stats};

#[test]
fn values_cross_both_ways() {
    let goose = Goose::start();
    assert_eq!(goose.add(40, 2), 42);
    assert!(goose.flip(false) && !goose.flip(true));
    assert_eq!(goose.half(3.0), 1.5);
    assert_eq!(goose.mass_g(2.5), 2.5);
    assert_eq!(goose.text(), b"Hello");
    assert_eq!(goose.part(b"abc"), b"bc");
    assert!(goose.nothing().is_empty());

    let mut y = [0.0; 3];
    goose.scale(&mut y, &[1.0, 2.0, 3.0], 2.0);
    assert_eq!(y, [2.0, 4.0, 6.0]);
    goose.scale(&mut [], &[], 2.0);

    let mut stats: Stats = goose.stats(&y);
    assert_eq!(({ stats.count }, { stats.mean }), (3, 4.0));
    goose.bump(&mut stats);
    assert_eq!(goose.by_value(stats), 4);
    assert_eq!(goose.mean_of(&stats), 4.0);
    assert_eq!(goose.total_count(&[stats, stats]), 8);

    let mut squares = vec![0; 1_000_000];
    goose.squares(&mut squares);
    assert!(squares.iter().zip(0..).all(|(s, i)| *s == i * i));
}

#[test]
fn a_failed_check_is_a_panic_and_goose_keeps_working() {
    let goose = Goose::start();
    assert_eq!((goose.count_calls(), goose.count_calls()), (1, 2));
    for round in 0..200 {
        let failures: [&dyn Fn() -> i64; 3] =
            [&|| goose.item(&[1, 2], 5), &|| goose.divide(1, 0), &|| {
                goose.stats(&[]).count.into()
            }];
        let failure = catch_unwind(AssertUnwindSafe(failures[round % 3])).unwrap_err();
        let message = failure.downcast_ref::<String>().unwrap();
        assert!(
            message.starts_with("goose: ") && message.contains("lib.goose:"),
            "{message}"
        );
        assert_eq!(goose.count_calls(), 1);
    }
}

#[test]
fn a_failure_inside_a_dropped_goose_does_not_block_the_next_one() {
    let failed = std::thread::spawn(|| Goose::start().divide(1, 0)).join();
    assert!(failed.is_err());
    assert_eq!(Goose::start().divide(6, 3), 2);
}

#[test]
fn starting_twice_on_one_thread_panics() {
    let _goose = Goose::start();
    assert!(catch_unwind(Goose::start).is_err());
}

#[test]
fn the_release_program_does_not_name_this_folder() {
    let here = env!("CARGO_MANIFEST_DIR");
    let exe = std::env::current_exe().unwrap();
    if !cfg!(debug_assertions) {
        let program = String::from_utf8_lossy(&std::fs::read(exe).unwrap()).replace('\\', "/");
        let goose = format!("{}/goose/lib.goose", here.replace('\\', "/"));
        assert!(!program.contains(&goose) && program.contains("lib.goose"));
    }
    assert!(
        Command::new("goose")
            .arg("version")
            .output()
            .unwrap()
            .status
            .success()
    );
}
