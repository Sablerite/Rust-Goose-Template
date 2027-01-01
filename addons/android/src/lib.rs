//! The part of the app written in Rust. Kotlin can call every function marked
//! `#[uniffi::export]`; import it there from `uniffi.app`.

uniffi::setup_scaffolding!();

#[uniffi::export]
pub fn greeting(name: String) -> String {
    format!("Hello {name}, from Rust")
}
