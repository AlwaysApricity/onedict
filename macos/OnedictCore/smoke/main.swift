// End-to-end smoke test: Swift → UniFFI → Rust core → SQLite → back to Swift.
// Proves the generated bindings actually drive the onedict-core library.
import Foundation

let args = CommandLine.arguments
guard args.count >= 3 else {
    FileHandle.standardError.write("usage: smoke <data_dir> <sample.mdx>\n".data(using: .utf8)!)
    exit(2)
}
let dataDir = args[1]
let mdxPath = args[2]

do {
    let engine = try OnedictEngine(dataDir: dataDir)
    print("core version: \(engine.version())")

    let id = try engine.import(mdxPath: mdxPath)
    print("imported dictionary id=\(id)")

    let dicts = try engine.dictionaries()
    for d in dicts {
        print("  dict #\(d.id) \(d.name) — \(d.entryCount) entries, enabled=\(d.enabled)")
    }

    let suggestions = try engine.suggest(query: "ser", limit: 5)
    print("suggest 'ser' → \(suggestions)")

    let entries = try engine.lookup(word: "serene")
    for e in entries {
        print("lookup 'serene' → [\(e.dictName)] \(e.headword): \(e.html)")
    }

    // @@@LINK redirect resolved by the core.
    let redirect = try engine.lookup(word: "colour")
    for e in redirect {
        print("lookup 'colour' (redirect) → \(e.html)")
    }

    // Word-form reduction flagged by the core.
    let lemma = try engine.lookup(word: "running")
    for e in lemma {
        print("lookup 'running' → \(e.headword) viaLemma=\(e.viaLemma)")
    }

    let nowFav = try engine.toggleFavorite(headword: "serene", dictId: id, sourceApp: "smoke-test")
    print("toggleFavorite 'serene' → \(nowFav)")
    print("favorites count: \(try engine.favorites(filter: nil).count)")

    print("SMOKE OK ✅")
} catch {
    FileHandle.standardError.write("SMOKE FAILED: \(error)\n".data(using: .utf8)!)
    exit(1)
}
