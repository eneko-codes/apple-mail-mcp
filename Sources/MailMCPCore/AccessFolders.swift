import Foundation

public struct AccessFolders: Sendable {
    let downloads: URL
    let readable: [URL]

    public init(downloads: URL? = nil, alsoReadable: [URL]? = nil) {
        let folder = downloads ?? UserHome.url.appendingPathComponent("Downloads", isDirectory: true)
        self.downloads = folder
        self.readable =
            [folder]
            + (alsoReadable
                ?? ["Desktop", "Documents", "Code"].map { UserHome.url.appendingPathComponent($0, isDirectory: true) })
    }

    var directory: URL { downloads }

    func isInside(_ path: String) -> Bool {
        let file = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        return readable.contains { file.hasPrefix($0.resolvingSymlinksInPath().path + "/") }
    }

    private func followed(_ path: String) throws -> String {
        let roots = readable.map { $0.resolvingSymlinksInPath().path }
        do {
            return try FinderAlias.following(path) { original in
                let file = URL(fileURLWithPath: original).resolvingSymlinksInPath().path
                return FinderAlias.processCanRead(original) && roots.contains { file == $0 || file.hasPrefix($0 + "/") }
            }
        } catch let problem as FinderAlias.Problem {
            throw ToolError.aliasNotFollowed(problem)
        }
    }

    func existing(_ raw: String, directories: Bool) throws -> String {
        let path = try followed(UserHome.expandingTilde(in: raw))
        guard path.hasPrefix("/"), isInside(path) else { throw ToolError.fileOutsideAllowedFolders(raw, folders: readable.map(\.lastPathComponent)) }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) else {
            throw ToolError.attachmentMissing(raw)
        }
        guard directories || !isDirectory.boolValue else { throw ToolError.attachmentIsFolder(raw) }
        return path
    }

    func files(_ requested: [String]) throws -> [String] {
        guard requested.count <= Configuration.attachmentsPerCall else {
            throw ToolError.badArgument(
                name: "attachments", reason: "at most \(Configuration.attachmentsPerCall) files are taken in one call")
        }
        return try requested.map { try existing($0, directories: false) }
    }

    static func safeName(_ name: String) -> String {
        let replaced = String(
            name.unicodeScalars.map { scalar -> Character in
                scalar == "/" || scalar == ":" || CharacterSet.controlCharacters.contains(scalar) ? "-" : Character(scalar)
            })
        let cleaned = replaced.trimmingCharacters(in: .whitespacesAndNewlines)
        let named = cleaned.isEmpty || cleaned.hasPrefix(".") ? "attachment" + cleaned : cleaned
        guard named.utf8.count > Configuration.fileNameBytes else { return named }
        let url = URL(fileURLWithPath: named)
        let ending = url.pathExtension.utf8.count <= 16 && !url.pathExtension.isEmpty ? "." + url.pathExtension : ""
        var stem = url.deletingPathExtension().lastPathComponent
        while (stem + ending).utf8.count > Configuration.fileNameBytes { stem.removeLast() }
        return stem + ending
    }

    static func numbered(_ name: String, _ number: Int) -> String {
        guard number > 1 else { return name }
        let url = URL(fileURLWithPath: name)
        let ending = url.pathExtension.isEmpty ? "" : "." + url.pathExtension
        return "\(url.deletingPathExtension().lastPathComponent) \(number)\(ending)"
    }

    func stagingURL(for name: String) -> URL {
        let ending = URL(fileURLWithPath: Self.safeName(name)).pathExtension
        let usable = ending.count <= 16 && ending.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
        return directory.appendingPathComponent(
            ".mail-attachment-\(UUID().uuidString)" + (usable && !ending.isEmpty ? "." + ending : ""),
            isDirectory: false)
    }

    func settle(_ staged: URL, as name: String) throws -> (url: URL, byteCount: Int) {
        defer { try? FileManager.default.removeItem(at: staged) }
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: staged.path),
            attributes[.type] as? FileAttributeType == .typeRegular,
            let byteCount = attributes[.size] as? Int
        else { throw ToolError.attachmentNotSaved }
        let wanted = Self.safeName(name)
        for number in 1...Configuration.attachmentNumberLimit {
            let target = directory.appendingPathComponent(Self.numbered(wanted, number), isDirectory: false)
            do {
                try FileManager.default.moveItem(at: staged, to: target)
                return (target, byteCount)
            } catch let error as CocoaError where error.code == .fileWriteFileExists {
                continue
            } catch {
                throw ToolError.attachmentNotMoved(reason: error.localizedDescription)
            }
        }
        throw ToolError.attachmentNotMoved(reason: "every numbered name up to \(Configuration.attachmentNumberLimit) is taken")
    }
}
