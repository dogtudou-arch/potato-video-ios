import Foundation

// Legacy builds could miss AVFoundation's completion location. Only inspect local
// package metadata to reunite an existing download with its exact playlist URL.
private final class LocalPlaylistManifest: NSObject, XMLParserDelegate {
    private var elements = [String]()
    private var value = ""
    private var playlist = ""
    private var states = [Bool]()
    static func completedURL(in package: URL) -> String? {
        let boot = package.appendingPathComponent("boot.xml")
        guard let size = try? boot.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 512 * 1024,
              let xml = try? Data(contentsOf: boot) else { return nil }
        let decoder = LocalPlaylistManifest()
        let parser = XMLParser(data: xml)
        parser.shouldProcessNamespaces = true
        parser.shouldResolveExternalEntities = false
        parser.delegate = decoder
        guard parser.parse(), !decoder.playlist.isEmpty,
              !decoder.states.isEmpty, decoder.states.allSatisfy({ $0 }) else { return nil }
        return decoder.playlist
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

    func completedPackages() -> [String: [String]] {
        let fm = FileManager.default
        let root = home.appendingPathComponent("Library", isDirectory: true)
        var index = [String: [String]]()
        let folders = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        for folder in folders where folder.lastPathComponent.hasPrefix("com.apple.UserManagedAssets") {
            let packages = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            for pkg in packages where pkg.pathExtension == "movpkg" {
                guard let relative = relative(pkg),
                      let key = LocalPlaylistManifest.completedURL(in: pkg) else { continue }
                index[key, default: []].append(relative)
            }
        }
        return index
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
