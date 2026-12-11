//
//  DictionaryLibrary.swift
//  Onedict
//
//  Optional "copy into the app's own library" step for imports.
//
//  By default a dictionary is only *referenced*: the database stores its
//  absolute path and every lookup reads the original `.mdx`/`.mdd` in place.
//  That keeps disk usage low but means deleting the originals breaks the
//  dictionary. When the user explicitly asks for it, this file copies the
//  dictionary's files into
//
//      ~/Library/Application Support/Onedict/Dictionaries/<name>/
//
//  and the import then targets that copy, so the originals become disposable.
//  Nothing here runs unless the user confirms the prompt.
//

import Foundation

enum DictionaryLibrary {
    /// Where copied dictionaries live. The directory is created lazily.
    static var root: URL {
        Engine.dataDirectory().appendingPathComponent("Dictionaries", isDirectory: true)
    }

    /// One file to copy, with its path relative to the dictionary's folder.
    struct Item {
        let source: URL
        let relativePath: String
        let bytes: Int64
    }

    /// Everything needed to make a self-contained copy of one dictionary.
    struct Plan {
        /// The `.mdx` the user picked (original location).
        let sourceMDX: URL
        /// Folder name inside the library (already sanitized, may be suffixed).
        let folderName: String
        let items: [Item]
        let totalBytes: Int64

        var sourceRelativePath: String { sourceMDX.lastPathComponent }
    }

    /// `true` when `path` already lives inside the app's library.
    static func isManaged(_ path: String, libraryRoot: URL = DictionaryLibrary.root) -> Bool {
        let base = libraryRoot.standardizedFileURL.path
        return path.standardizedPath().hasPrefix(base + "/")
    }

    /// Build a copy plan for `mdx`, or `nil` when there is nothing to copy
    /// (already managed, or the file is gone).
    ///
    /// Includes the `.mdx`, its same-basename `.mdd` volumes, and every loose
    /// asset beside it (CSS/JS/images/fonts, recursively) — the renderer serves
    /// those from the dictionary folder, so they have to travel with it. Other
    /// dictionaries' `.mdx`/`.mdd` files in the same folder are deliberately
    /// left behind (importing one Collins book must not duplicate the 292 MB
    /// audio `.mdd` of its sibling).
    static func makePlan(for mdx: URL, libraryRoot: URL = DictionaryLibrary.root) -> Plan? {
        let fm = FileManager.default
        let source = mdx.standardizedFileURL
        guard !isManaged(source.path, libraryRoot: libraryRoot) else { return nil }
        guard fm.fileExists(atPath: source.path) else { return nil }

        let dir = source.deletingLastPathComponent()
        let stem = source.deletingPathExtension().lastPathComponent
        let dirPath = dir.standardizedFileURL.path

        var items: [Item] = []
        var seen = Set<String>()

        func add(_ url: URL) {
            let standardized = url.standardizedFileURL
            guard seen.insert(standardized.path).inserted else { return }
            let relative: String
            if standardized.path.hasPrefix(dirPath + "/") {
                relative = String(standardized.path.dropFirst(dirPath.count + 1))
            } else {
                relative = standardized.lastPathComponent
            }
            items.append(Item(source: standardized,
                              relativePath: relative,
                              bytes: fileSize(standardized)))
        }

        add(source)
        for volume in mddVolumes(stem: stem, in: dir) {
            add(volume)
        }

        // Loose assets: everything in the folder except other dictionaries'
        // `.mdx`/`.mdd` (and hidden junk such as .DS_Store).
        if let enumerator = fm.enumerator(
            at: dir,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) {
            for case let url as URL in enumerator {
                let ext = url.pathExtension.lowercased()
                if ext == "mdx" || ext == "mdd" { continue }
                if (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile != true {
                    continue
                }
                add(url)
            }
        }

        let total = items.reduce(Int64(0)) { $0 + $1.bytes }

        return Plan(sourceMDX: source,
                    folderName: sanitizedFolderName(stem),
                    items: items,
                    totalBytes: total)
    }

    /// Copy `plan` into `libraryRoot` and return the copied `.mdx` URL.
    ///
    /// The copy is staged in a temporary folder and then moved into place, so a
    /// failure (or a quit mid-transfer) never leaves a half dictionary behind.
    /// If an identical copy is already there (same `.mdx` size), it is reused.
    @discardableResult
    static func copy(_ plan: Plan, into libraryRoot: URL = DictionaryLibrary.root) throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: libraryRoot, withIntermediateDirectories: true)

        let (destination, exists) = try destination(for: plan, in: libraryRoot)
        let copiedMDX = destination.appendingPathComponent(plan.sourceRelativePath)
        if exists {
            return copiedMDX
        }

        let staging = libraryRoot.appendingPathComponent(
            ".\(plan.folderName).copy-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        do {
            for item in plan.items {
                let target = staging.appendingPathComponent(item.relativePath)
                try fm.createDirectory(at: target.deletingLastPathComponent(),
                                       withIntermediateDirectories: true)
                try fm.copyItem(at: item.source, to: target)
            }
            try fm.moveItem(at: staging, to: destination)
        } catch {
            try? fm.removeItem(at: staging)
            throw error
        }
        return copiedMDX
    }

    // MARK: - Helpers

    /// Pick a destination folder: reuse an existing copy of the same dictionary,
    /// otherwise `Name`, `Name (2)`, …
    private static func destination(for plan: Plan, in root: URL) throws -> (URL, Bool) {
        let fm = FileManager.default
        var candidate = root.appendingPathComponent(plan.folderName, isDirectory: true)
        var attempt = 2
        while fm.fileExists(atPath: candidate.path) {
            let existingMDX = candidate.appendingPathComponent(plan.sourceRelativePath)
            if fm.fileExists(atPath: existingMDX.path),
               fileSize(existingMDX) == fileSize(plan.sourceMDX) {
                return (candidate, true)
            }
            candidate = root.appendingPathComponent("\(plan.folderName) (\(attempt))", isDirectory: true)
            attempt += 1
        }
        return (candidate, false)
    }

    /// Same discovery rule as the Rust core: `foo.mdd`, `foo.1.mdd`, … up to the
    /// first gap after volume 1.
    private static func mddVolumes(stem: String, in dir: URL) -> [URL] {
        let fm = FileManager.default
        var out: [URL] = []
        let plain = dir.appendingPathComponent("\(stem).mdd")
        if fm.fileExists(atPath: plain.path) { out.append(plain) }
        for n in 1...32 {
            let volume = dir.appendingPathComponent("\(stem).\(n).mdd")
            if fm.fileExists(atPath: volume.path) {
                out.append(volume)
            } else if n > 1 {
                break
            }
        }
        return out
    }

    private static func fileSize(_ url: URL) -> Int64 {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey])
        return Int64(values?.fileSize ?? 0)
    }

    private static func sanitizedFolderName(_ name: String) -> String {
        let illegal = CharacterSet(charactersIn: "/:\\?%*|\"<>")
        let cleaned = name
            .components(separatedBy: illegal).joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "Dictionary" : cleaned
    }
}

private extension String {
    func standardizedPath() -> String {
        URL(fileURLWithPath: self).standardizedFileURL.path
    }
}
