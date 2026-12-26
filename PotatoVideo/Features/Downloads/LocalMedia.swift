import Foundation

// Legacy builds could miss AVFoundation's completion location. Only inspect local
// package metadata to reunite an existing download with its exact playlist URL.
private final class LocalPlaylistManifest: NSObject, XMLParserDelegate {
    private var elements = [String]()
    private var value = ""
    private var playlist = ""
    private var states = [Bool]()
    static func read(in package: URL) -> (url: String, complete: Bool)? {
        let boot = package.appendingPathComponent("boot.xml")
        guard let metadata = try? boot.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              metadata.isRegularFile == true, metadata.isSymbolicLink == false,
              let size = metadata.fileSize, size > 0, size <= 512 * 1024,
              let xml = try? Data(contentsOf: boot) else { return nil }
        let decoder = LocalPlaylistManifest()
        let parser = XMLParser(data: xml)
        parser.shouldProcessNamespaces = true
        parser.shouldResolveExternalEntities = false
        parser.delegate = decoder
        guard parser.parse(), !decoder.playlist.isEmpty, !decoder.states.isEmpty else { return nil }
        return (decoder.playlist, decoder.states.allSatisfy { $0 })
    }
    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String]) {
        elements.append(name)
        value = ""
    }
    func parser(_ parser: XMLParser, foundCharacters text: String) { value += text }
    func parser(_ parser: XMLParser, foundCDATA data: Data) { value += String(decoding: data, as: UTF8.self) }
    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        let field = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if elements.suffix(2).elementsEqual(["MasterPlaylist","NetworkURL"]) { playlist = field }
        if elements.suffix(2).elementsEqual(["Stream","Complete"]) { states.append(field == "YES") }
        _ = elements.popLast()
        value = ""
    }
}

struct LocalMedia {
    static let shared = LocalMedia(home: URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true))
    private let home: URL

    init(home: URL) {
        self.home = home.resolvingSymlinksInPath()
    }

    func relative(_ location: URL) -> String? {
        let path = location.resolvingSymlinksInPath().path
        let base = home.path + "/"
        guard location.isFileURL, path.hasPrefix(base) else { return nil }
        let value = String(path.dropFirst(base.count))
        guard value.hasPrefix("Library/") || value.hasPrefix("Documents/") else { return nil }
        return value
    }

    func file(_ path: String?) -> URL? {
        guard let path, !path.split(separator: "/").contains("..") else { return nil }
        let url = home.appendingPathComponent(path)
        guard relative(url) == path, FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }

    private func packages() -> [URL] {
        let fm = FileManager.default
        let root = home.appendingPathComponent("Library", isDirectory: true)
        var result = [URL]()
        // Resolving a URL can change /var to /private/var on Apple systems.
        // Compare canonical locations via relative(_:) instead of raw paths.
        let folders = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        for folder in folders where folder.lastPathComponent.hasPrefix("com.apple.UserManagedAssets") {
            guard relative(folder) == "Library/" + folder.lastPathComponent else { continue }
            let contents = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            for url in contents where url.pathExtension == "movpkg" {
                let path = "Library/" + folder.lastPathComponent + "/" + url.lastPathComponent
                guard relative(url) == path else { continue }
                result.append(url)
            }
        }
        return result
    }

    func completedPackages() -> [String: [String]] {
        var index = [String: [String]]()
        for pkg in packages() {
            guard let relative = relative(pkg),
                  let manifest = LocalPlaylistManifest.read(in: pkg), manifest.complete else { continue }
            index[manifest.url, default: []].append(relative)
        }
        return index
    }

    struct TransferSample {
        let path: String
        let bytes: Int64
        let modified: Date
    }

    // AVFoundation may be writing fragments while the delegate has no progress.
    // This read-only fallback must never promote a partial package to playable.
    func transferSamples(for playlists: Set<String>, since: [String: Date],
                         knownPaths: [String: String]) -> [String: TransferSample] {
        var remaining = playlists
        var samples = [String: TransferSample]()
        func inspect(_ package: URL, created: Date, expected: String? = nil) {
            guard let manifest = LocalPlaylistManifest.read(in: package),
                  expected == nil || expected == manifest.url,
                  remaining.contains(manifest.url) else { return }
            if let start = since[manifest.url], created.timeIntervalSince(start) < -2 { return }
            // A new empty or complete package also supersedes previous attempts.
            remaining.remove(manifest.url)
            guard !manifest.complete else { return }
            samples[manifest.url] = fragmentSample(in: package)
        }

        for key in playlists {
            guard let package = file(knownPaths[key]), package.pathExtension == "movpkg",
                  let created = try? package.resourceValues(forKeys: [.creationDateKey]).creationDate else { continue }
            inspect(package, created: created, expected: key)
        }
        guard !remaining.isEmpty else { return samples }
        // Legacy tasks may lack a destination. Walk newest-first, stopping as soon
        // as each URL has a match. Never sum fragments from earlier retries.
        let cutoff = remaining.map { since[$0] ?? Date.distantPast }.min() ?? .distantPast
        let recent = packages().compactMap { url -> (URL, Date)? in
            guard let created = try? url.resourceValues(forKeys: [.creationDateKey]).creationDate,
                  created.timeIntervalSince(cutoff) >= -2 else { return nil }
            return (url, created)
        }
        for (package, created) in recent.sorted(by: { $0.1 > $1.1 }) {
            inspect(package, created: created)
            if remaining.isEmpty { break }
        }
        return samples
    }

    private func fragmentSample(in package: URL) -> TransferSample? {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]
        guard let entries = FileManager.default.enumerator(at: package, includingPropertiesForKeys: Array(keys),
                                                          options: [.skipsHiddenFiles]) else { return nil }
        var bytes: Int64 = 0
        var modified = Date.distantPast
        for case let file as URL in entries {
            guard let info = try? file.resourceValues(forKeys: keys), info.isSymbolicLink == false else {
                entries.skipDescendants()
                continue
            }
            guard info.isRegularFile == true, file.pathExtension == "frag",
                  let size = info.fileSize, size > 0, let date = info.contentModificationDate else { continue }
            bytes += Int64(size)
            modified = max(modified, date)
        }
        guard bytes > 0, let path = relative(package) else { return nil }
        return TransferSample(path: path, bytes: bytes, modified: modified)
    }

    func deleteFile(_ path: String, owner: String) throws {
        guard let url = file(path),
              (url.pathExtension == "movpkg" && path.hasPrefix("Library/")) ||
              (path.hasPrefix("Library/Application Support/Offline/") && url.deletingPathExtension().lastPathComponent == owner)
        else { return }
        try FileManager.default.removeItem(at: url)
    }

    // Persist direct video downloads under the original layout. HLS assets
    // remain at their system-managed locations.
    func storeDirect(_ location: URL, id: UUID, originalURL: URL?) throws -> URL {
        let fm = FileManager.default
        var dir = home.appendingPathComponent("Library/Application Support/Offline", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        var attr = URLResourceValues()
        attr.isExcludedFromBackup = true
        try dir.setResourceValues(attr)
        let ext = originalURL?.pathExtension.lowercased() ?? ""
        let file = dir.appendingPathComponent(id.uuidString).appendingPathExtension(["m4v", "mov"].contains(ext) ? ext : "mp4")
        try fm.moveItem(at: location, to: file)
        return file
    }
}
