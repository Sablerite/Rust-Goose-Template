//! Calls the functions exported by `lib.goose`. `build.rs` writes one method on
//! [`Goose`] for each of them.

use std::cell::Cell;
use std::sync::{Mutex, MutexGuard, PoisonError};

#[allow(warnings, clippy::all)]
mod ffi {
    include!(concat!(env!("OUT_DIR"), "/ffi.rs"));
}

include!(concat!(env!("OUT_DIR"), "/methods.rs"));

static RUNNING: Mutex<()> = Mutex::new(());

thread_local! {
    static HERE: Cell<bool> = const { Cell::new(false) };
}

/// The running Goose runtime. There is one per process, and it stays on the
/// thread that started it. Dropping it stops the runtime.
///
/// ```compile_fail,E0277
/// let goose = goose::Goose::start();
/// std::thread::spawn(move || drop(goose));
/// ```
#[derive(Debug)]
pub struct Goose {
    _only: MutexGuard<'static, ()>,
}

impl Goose {
    /// Starts the runtime. If another thread has it, this waits until that
    /// thread drops it.
    ///
    /// # Panics
    ///
    /// If this thread already has one.
    #[must_use]
    pub fn start() -> Self {
        assert!(!HERE.get(), "this thread already has a running Goose");
        let only = RUNNING.lock().unwrap_or_else(PoisonError::into_inner);
        HERE.set(true);
        // SAFETY: holding the lock means no other runtime is running.
        unsafe { ffi::rust_goose_start() };
        Self { _only: only }
    }
}

impl Drop for Goose {
    fn drop(&mut self) {
        // SAFETY: the lock guard cannot change threads, so this is the thread
        // that started the runtime.
        unsafe { ffi::goose_exit() };
        HERE.set(false);
    }
}

/// Turns the message of a failed Goose call, if there is one, into a panic.
#[track_caller]
fn check(message: *mut u8, len: i64) {
    if message.is_null() {
        return;
    }
    // SAFETY: a failed call returns `len` bytes that are ours to free.
    let text = unsafe {
        let bytes = std::slice::from_raw_parts(message, len as usize);
        let text = String::from_utf8_lossy(bytes).trim_end().to_owned();
        ffi::rust_goose_free(message);
        text
    };
    panic!("goose: {text}");
}
