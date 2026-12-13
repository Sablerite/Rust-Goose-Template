//! Goose's memory is reused between calls and handed back at shutdown.
//!
//! Goose frees a scope's data by moving a pointer back, and keeps the pages
//! for the next call. So repeated calls must not grow the process, and
//! shutting the runtime down must return what it committed. Windows only:
//! that is where this test can read commit.
//!
//! "Commit" is memory the process has asked the system to back with RAM or
//! the page file: what growing data costs. Address space that is only
//! reserved (Goose reserves 2 GiB per data stack) is not counted.
#![cfg(windows)]

use std::mem::size_of;

use rgt_app_core::testing::with_goose;
use windows_sys::Win32::System::ProcessStatus::{
    GetProcessMemoryInfo, PROCESS_MEMORY_COUNTERS, PROCESS_MEMORY_COUNTERS_EX,
};
use windows_sys::Win32::System::Threading::GetCurrentProcess;

/// Memory committed by this process right now, in bytes.
fn current_commit() -> u64 {
    let mut info = PROCESS_MEMORY_COUNTERS_EX::default();
    let size = u32::try_from(size_of::<PROCESS_MEMORY_COUNTERS_EX>()).expect("a small struct");
    // SAFETY: GetCurrentProcess has no preconditions; it returns a
    // pseudo-handle that needs no closing.
    let me = unsafe { GetCurrentProcess() };
    // SAFETY: `info` is a valid, writable PROCESS_MEMORY_COUNTERS_EX and
    // `size` is its exact size, which tells Windows to fill the _EX form.
    let ok = unsafe {
        GetProcessMemoryInfo(me, (&raw mut info).cast::<PROCESS_MEMORY_COUNTERS>(), size)
    };
    assert_ne!(ok, 0, "Windows did not report this process's memory");
    info.PrivateUsage as u64
}

/// Allowed drift: 2% plus 1 MiB, for the allocator and the test harness.
fn limit(base: u64) -> u64 {
    base + base / 50 + (1 << 20)
}

#[test]
fn repeated_calls_do_not_grow_memory() {
    with_goose(|goose| {
        let first = goose.count_primes(2_000_000); // warm up: the data stack commits its pages
        let base = current_commit();
        for _ in 0..50 {
            assert_eq!(goose.count_primes(2_000_000), first);
        }
        let after = current_commit();
        assert!(
            after <= limit(base),
            "commit grew from {base} to {after} bytes over 50 calls"
        );
    });
}

#[test]
fn shutdown_returns_goose_memory() {
    let before = current_commit();
    let mut during = 0;
    with_goose(|goose| {
        // Well over the allowed drift, so a leak could not hide in it.
        goose.count_primes(64_000_000);
        during = current_commit();
    });
    let after = current_commit();
    assert!(
        during > limit(before),
        "the work should have committed memory: {before} -> {during}"
    );
    assert!(
        after <= limit(before),
        "shutdown kept memory: {before} before, {during} during, {after} after"
    );
}
