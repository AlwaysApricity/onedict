import Foundation

/// Thin Swift wrapper over the UniFFI `OnedictEngine`. The Rust core serializes
/// all access internally (a `Mutex<Library>`), so it is safe to call from any
/// thread — `@unchecked Sendable` reflects that invariant. Heavy calls
/// (`import`) are dispatched off the main thread by callers so queries never
/// block the UI (技术方案 §9).
final class Engine: @unchecked Sendable {
    /// Shared instance used by both the SwiftUI state and the AppKit selection
    /// service / HUD, so they query the same core (and index cache).
    static let shared: Engine? = try? Engine()

    private let inner: OnedictEngine

    private init() throws {
        let dir = Engine.dataDirectory()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        inner = try OnedictEngine(dataDir: dir.path)
    }

    /// `~/Library/Application Support/Onedict/` (PRD §8).
    static func dataDirectory() -> URL {
        let base = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base.appendingPathComponent("Onedict", isDirectory: true)
    }

    func version() -> String { inner.version() }

    // F1
    func importDictionary(_ path: String) throws -> Int64 {
        try inner.`import`(mdxPath: path)
    }
    func dictionaries() throws -> [FfiDictInfo] { try inner.dictionaries() }
    func setEnabled(_ id: Int64, _ enabled: Bool) throws {
        try inner.setEnabled(dictId: id, enabled: enabled)
    }
    func reorder(_ ids: [Int64]) throws { try inner.reorder(orderedIds: ids) }
    func remove(_ id: Int64) throws { try inner.remove(dictId: id) }
    /// Display-name only; the `.mdx/.mdd` files are never touched.
    func renameDictionary(_ id: Int64, _ name: String) throws {
        try inner.renameDictionary(dictId: id, name: name)
    }

    // F2
    func suggest(_ q: String, limit: UInt32 = 15) throws -> [String] {
        try inner.suggest(query: q, limit: limit)
    }
    func didYouMean(_ q: String, limit: UInt32 = 8) throws -> [String] {
        try inner.didYouMean(query: q, limit: limit)
    }
    func lookup(_ w: String) throws -> [FfiEntry] { try inner.lookup(word: w) }
    func renderPage(_ w: String, dark: Bool, fontPx: Float, smartInvert: Bool) throws -> String? {
        try inner.renderPage(word: w, dark: dark, fontPx: fontPx, smartInvert: smartInvert)
    }
    /// F4: aggregated lookup + Wikipedia (zh/en fetched only when enabled).
    /// Cache-only — call `prefetchWiki` first to warm the cache off the lock.
    func renderPage(_ w: String, dark: Bool, fontPx: Float, wikiZh: Bool, wikiEn: Bool,
                    smartInvert: Bool) throws -> String? {
        try inner.renderPageExt(word: w, dark: dark, fontPx: fontPx, wikiZh: wikiZh, wikiEn: wikiEn,
                                smartInvert: smartInvert)
    }
    /// R3: render ONE dict's entry for the 划词 HUD (compact, Shadow-DOM isolated).
    /// `nil` when the word has no entry in that dictionary.
    func renderHud(_ w: String, dictId: Int64, dark: Bool, fontPx: Float, smartInvert: Bool) throws -> String? {
        try inner.renderHud(word: w, dictId: dictId, dark: dark, fontPx: fontPx, smartInvert: smartInvert)
    }
    /// Warm the wiki cache with the network fetch OFF the Library lock (F4).
    func prefetchWiki(_ w: String, wikiZh: Bool, wikiEn: Bool) throws {
        try inner.prefetchWiki(word: w, wikiZh: wikiZh, wikiEn: wikiEn)
    }

    // §4 resources for onedict://
    func resource(_ id: Int64, _ path: String) -> FfiResource? {
        try? inner.resource(dictId: id, path: path)
    }

    // F7 / F8
    func toggleFavorite(_ w: String, _ id: Int64, _ app: String) throws -> Bool {
        try inner.toggleFavorite(headword: w, dictId: id, sourceApp: app)
    }
    func isFavorited(_ w: String, _ id: Int64) throws -> Bool {
        try inner.isFavorited(headword: w, dictId: id)
    }
    func neighbors(_ w: String, count: UInt32) throws -> [String] {
        try inner.neighbors(word: w, count: count)
    }
    func favorites(_ filter: String?) throws -> [FfiFavorite] {
        try inner.favorites(filter: filter)
    }
    func recordHistory(_ w: String) throws { try inner.recordHistory(headword: w) }
    func history(limit: UInt32 = 200) throws -> [FfiHistoryItem] {
        try inner.history(limit: limit)
    }
    func clearHistory() throws { try inner.clearHistory() }
    func deleteHistory(_ w: String) throws { try inner.deleteHistory(headword: w) }
}

/// Run blocking core work off the main thread. Uses a background dispatch
/// queue + continuation (rather than `Task.detached`) so it can return the
/// UniFFI record types, which are not `Sendable`.
func offMain<T>(_ work: @escaping () throws -> T) async throws -> T {
    try await withCheckedThrowingContinuation { cont in
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                cont.resume(returning: try work())
            } catch {
                cont.resume(throwing: error)
            }
        }
    }
}
