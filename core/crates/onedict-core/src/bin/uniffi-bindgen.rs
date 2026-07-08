//! Bindgen entry point: generates the Swift (or other) bindings from the
//! compiled library. Build with `--features ffi`, then e.g.:
//!
//! ```sh
//! cargo run --features ffi --bin uniffi-bindgen -- \
//!     generate --library target/debug/libonedict_core.dylib \
//!     --language swift --out-dir ../../bindings/swift
//! ```
fn main() {
    uniffi::uniffi_bindgen_main()
}
