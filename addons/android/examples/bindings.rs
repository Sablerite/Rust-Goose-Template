//! Writes the Kotlin side of `src/lib.rs`. The Android build runs it.

fn main() {
    uniffi::uniffi_bindgen_main();
}
