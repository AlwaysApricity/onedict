//! # onedict-core
//!
//! The platform-independent core of 一典 Onedict (README §1). 100% free of any
//! macOS/UI dependency so it can be reused across macOS / Windows / iOS /
//! Android / HarmonyOS behind a single UniFFI binding.
//!
//! Modules map 1:1 to 技术方案 §1:
//! - [`mdict`]  — MDX/MDD parsing (v1/v2; none/LZO/zlib; UTF-8/16/GBK/Big5)
//! - [`index`]  — SQLite index: prefix/wildcard/approximate lookup
//! - [`normalize`], [`lemmatize`] — matching helpers
//! - [`query`]  — (see [`library`]) multi-dictionary aggregation
//! - [`store`]  — favorites / history
//! - [`wiki`]   — Wikipedia REST client + 7-day cache
//! - [`server`] — `onedict://` resource + Shadow-DOM aggregation rendering
//! - [`library`] — the [`Library`] façade the UI drives
//!
//! Clean-room: parsing is written from public reverse-engineering docs, not
//! copied from any GPL source (README §1 / 技术方案 §11).

pub mod error;
pub mod index;
pub mod lemmatize;
pub mod library;
pub mod mdict;
pub mod normalize;
pub mod server;
pub mod store;
pub mod wiki;

#[cfg(feature = "ffi")]
mod ffi;

// UniFFI scaffolding for the Swift↔Rust bridge (enabled by the `ffi` feature).
#[cfg(feature = "ffi")]
uniffi::setup_scaffolding!();

pub use error::{Error, Result};
pub use index::{DictRow, EntryHit, Index};
pub use library::{DictEntry, Library};
pub use mdict::{Encoding, Header, KeyEntry, Mdict};
pub use wiki::{WikiLang, WikiSummary};

/// Core version, surfaced in the About screen and CLI.
pub const VERSION: &str = env!("CARGO_PKG_VERSION");
