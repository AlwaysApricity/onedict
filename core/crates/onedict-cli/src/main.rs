//! `onedict` — the M1 command-line validation tool (README §5 / PRD §10).
//!
//! Runs the platform-independent core against real `.mdx`/`.mdd` files so the
//! parser, index and query paths can be verified before any UI exists — e.g.
//! `onedict bench dict.mdx` checks the "100 MB → index ≤ 10 s" budget.

use std::path::PathBuf;
use std::time::Instant;

use anyhow::{Context, Result};
use clap::{Parser, Subcommand};

use onedict_core::{Library, Mdict, WikiLang};

#[derive(Parser)]
#[command(name = "onedict", version, about = "一典 Onedict core CLI (M1)")]
struct Cli {
    #[command(subcommand)]
    cmd: Command,
}

#[derive(Subcommand)]
enum Command {
    /// Print header metadata and entry count for an .mdx/.mdd.
    Info { path: PathBuf },
    /// List headwords (or MDD resource paths).
    Keys {
        path: PathBuf,
        #[arg(long, default_value_t = 20)]
        limit: usize,
    },
    /// Look up an exact headword directly in one .mdx (prints entry HTML).
    Lookup { path: PathBuf, word: String },
    /// Time index construction for an .mdx (parse + SQLite build).
    Bench { path: PathBuf },
    /// Import an .mdx (with its .mdd) into a library data directory.
    Import { data_dir: PathBuf, path: PathBuf },
    /// Prefix/wildcard suggestions against an imported library.
    Suggest {
        data_dir: PathBuf,
        prefix: String,
        #[arg(long, default_value_t = 15)]
        limit: usize,
    },
    /// Aggregated multi-dictionary lookup against an imported library.
    Query { data_dir: PathBuf, word: String },
    /// Warm-connection latency: run a prefix query N times in one process.
    BenchQuery {
        data_dir: PathBuf,
        prefix: String,
        #[arg(long, default_value_t = 200)]
        iters: usize,
    },
    /// List dictionaries registered in a library.
    List { data_dir: PathBuf },
    /// Fetch a Wikipedia summary (requires building with `--features net`).
    Wiki {
        data_dir: PathBuf,
        word: String,
        #[arg(long, default_value = "en")]
        lang: String,
    },
}

fn main() -> Result<()> {
    let cli = Cli::parse();
    match cli.cmd {
        Command::Info { path } => info(&path),
        Command::Keys { path, limit } => keys(&path, limit),
        Command::Lookup { path, word } => lookup_one(&path, &word),
        Command::Bench { path } => bench(&path),
        Command::Import { data_dir, path } => import(&data_dir, &path),
        Command::Suggest { data_dir, prefix, limit } => suggest(&data_dir, &prefix, limit),
        Command::Query { data_dir, word } => query(&data_dir, &word),
        Command::BenchQuery { data_dir, prefix, iters } => bench_query(&data_dir, &prefix, iters),
        Command::List { data_dir } => list(&data_dir),
        Command::Wiki { data_dir, word, lang } => wiki(&data_dir, &word, &lang),
    }
}

fn open_any(path: &PathBuf) -> Result<Mdict> {
    let is_mdd = path
        .extension()
        .map(|e| e.eq_ignore_ascii_case("mdd"))
        .unwrap_or(false);
    let m = if is_mdd {
        Mdict::open_mdd(path)
    } else {
        Mdict::open_mdx(path)
    }
    .with_context(|| format!("打开 {} 失败", path.display()))?;
    Ok(m)
}

fn info(path: &PathBuf) -> Result<()> {
    let m = open_any(path)?;
    let h = &m.header;
    println!("文件      : {}", path.display());
    println!("类型      : {}", if m.is_mdd() { "MDD 资源" } else { "MDX 词典" });
    println!("引擎版本  : {}", h.version);
    println!("编码      : {:?}", h.encoding);
    println!("名称      : {}", h.title().unwrap_or("(无)"));
    if let Some(d) = h.description() {
        println!("简介      : {}", truncate(d, 120));
    }
    println!("词条数    : {}", m.entry_count());
    Ok(())
}

fn keys(path: &PathBuf, limit: usize) -> Result<()> {
    let m = open_any(path)?;
    for k in m.keys().iter().take(limit) {
        println!("{:>12}  {}", k.offset, k.text);
    }
    if m.entry_count() > limit {
        println!("… 共 {} 条", m.entry_count());
    }
    Ok(())
}

fn lookup_one(path: &PathBuf, word: &str) -> Result<()> {
    let m = open_any(path)?;
    let mut found = false;
    for k in m.keys() {
        if k.text.eq_ignore_ascii_case(word) {
            println!("── {} @ {} ──", k.text, k.offset);
            println!("{}", m.record_text(k.offset)?);
            found = true;
        }
    }
    if !found {
        println!("未找到「{word}」。");
    }
    Ok(())
}

fn bench(path: &PathBuf) -> Result<()> {
    let size_mb = std::fs::metadata(path)?.len() as f64 / (1024.0 * 1024.0);

    let t0 = Instant::now();
    let m = open_any(path)?;
    let parse_ms = t0.elapsed().as_secs_f64() * 1000.0;

    let idx = onedict_core::Index::open_in_memory()?;
    let t1 = Instant::now();
    let id = idx.upsert_dictionary(
        m.header.title().unwrap_or("dict"),
        &path.to_string_lossy(),
        &[],
        m.entry_count() as i64,
        "bench",
    )?;
    let n = idx.index_entries(id, &m)?;
    let index_ms = t1.elapsed().as_secs_f64() * 1000.0;

    println!("文件大小      : {size_mb:.1} MB");
    println!("词条数        : {n}");
    println!("解析头+键索引 : {parse_ms:.1} ms");
    println!("建索引        : {index_ms:.1} ms");
    if size_mb >= 1.0 {
        let per_100mb = index_ms / size_mb * 100.0;
        println!(
            "外推 100MB    : {:.1} s  {}",
            per_100mb / 1000.0,
            if per_100mb <= 10_000.0 { "达标 ✓" } else { "需优化 ✗" }
        );
    } else {
        let rate = n as f64 / (index_ms / 1000.0).max(1e-6);
        println!("建索引速率    : {rate:.0} 条/秒 (样本过小，不外推 100MB)");
    }
    Ok(())
}

fn import(data_dir: &PathBuf, path: &PathBuf) -> Result<()> {
    let mut lib = Library::open(data_dir)?;
    let id = lib.import(path)?;
    let row = lib
        .dictionaries()?
        .into_iter()
        .find(|d| d.id == id)
        .context("导入后未找到词典")?;
    println!("已导入 #{id}  {}  ({} 条)", row.name, row.entry_count);
    if !row.mdd_paths.is_empty() {
        println!("关联资源: {}", row.mdd_paths.join(", "));
    }
    Ok(())
}

fn suggest(data_dir: &PathBuf, prefix: &str, limit: usize) -> Result<()> {
    let lib = Library::open(data_dir)?;
    let t0 = Instant::now();
    let s = lib.suggest(prefix, limit)?;
    let us = t0.elapsed().as_micros();
    if s.is_empty() {
        println!("(无候选)");
    }
    for w in &s {
        println!("{w}");
    }
    println!("— {} 条，{}µs", s.len(), us);
    Ok(())
}

fn query(data_dir: &PathBuf, word: &str) -> Result<()> {
    let lib = Library::open(data_dir)?;
    let hits = lib.lookup(word)?;
    if hits.is_empty() {
        println!("未命中「{word}」。");
        let dym = lib.did_you_mean(word, 8)?;
        if !dym.is_empty() {
            println!("你可能想找: {}", dym.join(" · "));
        }
        return Ok(());
    }
    lib.record_history(word).ok();
    for e in hits {
        let tag = if e.via_lemma { "（词形还原）" } else { "" };
        println!("\n══ {} · {}{} ══", e.dict_name, e.headword, tag);
        println!("{}", truncate(&e.html, 800));
    }
    Ok(())
}

fn bench_query(data_dir: &PathBuf, prefix: &str, iters: usize) -> Result<()> {
    let lib = Library::open(data_dir)?;
    // Warm the connection's page cache once, then measure.
    let _ = lib.suggest(prefix, 15)?;
    let mut times: Vec<u128> = Vec::with_capacity(iters);
    for _ in 0..iters {
        let t0 = Instant::now();
        let _ = lib.suggest(prefix, 15)?;
        times.push(t0.elapsed().as_micros());
    }
    times.sort_unstable();
    let median = times[times.len() / 2];
    let p95 = times[(times.len() as f64 * 0.95) as usize];
    println!(
        "warm 前缀查询「{prefix}」× {iters}: 中位 {}µs · p95 {}µs · 最快 {}µs  {}",
        median,
        p95,
        times[0],
        if median <= 10_000 { "(<10ms ✓)" } else { "(需优化)" }
    );
    Ok(())
}

fn list(data_dir: &PathBuf) -> Result<()> {
    let lib = Library::open(data_dir)?;
    for d in lib.dictionaries()? {
        println!(
            "#{:<3} [{}] {:<24} {:>8} 条  order={}",
            d.id,
            if d.enabled { "✓" } else { " " },
            truncate(&d.name, 24),
            d.entry_count,
            d.sort_order
        );
    }
    Ok(())
}

fn wiki(data_dir: &PathBuf, word: &str, lang: &str) -> Result<()> {
    let lib = Library::open(data_dir)?;
    let l = if lang.eq_ignore_ascii_case("zh") {
        WikiLang::Zh
    } else {
        WikiLang::En
    };
    match lib.wiki(word, l)? {
        Some(s) => {
            println!("{} — {}", s.title, s.page_url);
            println!("{}", truncate(&s.extract, 500));
        }
        None => println!("(维基百科无结果或未联网；发布版将静默隐藏该分节)"),
    }
    Ok(())
}

fn truncate(s: &str, max: usize) -> String {
    if s.chars().count() <= max {
        s.to_string()
    } else {
        let t: String = s.chars().take(max).collect();
        format!("{t}…")
    }
}
