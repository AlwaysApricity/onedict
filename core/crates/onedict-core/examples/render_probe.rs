//! Dev probe: render one word through the real Library and report what the page contains.
//!
//!   cargo run -p onedict-core --example render_probe -- <data-dir> <word> [out.html]

use onedict_core::Library;

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let mut args = std::env::args().skip(1);
    let dir = args.next().ok_or("usage: render_probe <data-dir> <word> [out.html]")?;
    let word = args.next().ok_or("usage: render_probe <data-dir> <word> [out.html]")?;

    let lib = Library::open(&dir)?;
    let page = lib.render_page(&word, false, 15.5, true)?.unwrap_or_default();
    println!("page bytes          = {}", page.len());
    println!("has __odMountScripts= {}", page.contains("__odMountScripts"));
    println!("has __odShims       = {}", page.contains("__odShims"));
    println!("has IAESD.js source = {}", page.contains("IAESD"));
    println!("has iaesd_data      = {}", page.contains("iaesd_data"));
    println!("payload scripts key = {}", page.contains("\"s\":["));

    if let Some(out) = args.next() {
        std::fs::write(out, &page)?;
    }
    Ok(())
}
