//! Dev helper: dump one MDD resource to stdout.
//!
//!   cargo run -p onedict-core --example dump_resource -- dict.mdd /oald10.js > oald10.js

use std::io::Write;

use onedict_core::Mdict;

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let mut args = std::env::args().skip(1);
    let dict = args.next().ok_or("usage: dump_resource <mdd> <resource-path>")?;
    let resource = args.next().ok_or("usage: dump_resource <mdd> <resource-path>")?;

    let mdd = Mdict::open_mdd(&dict)?;
    match mdd.resource(&resource)? {
        Some(bytes) => {
            std::io::stdout().write_all(&bytes)?;
            Ok(())
        }
        None => Err(format!("resource not found: {resource}").into()),
    }
}
