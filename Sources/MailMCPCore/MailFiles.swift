import Foundation

public struct MailFiles: Sendable {
    let folders: ChosenFolders

    public init(folders: ChosenFolders = .shared) { self.folders = folders }

    func destination() throws -> URL {
        guard let folder = folders.destination else { throw ToolError.noFolderChosen }
        return folder
    }

    private func followed(_ path: String) throws -> String {
        do {
            return try FinderAlias.following(path) { original in
                FinderAlias.processCanRead(original) && folders.contains(URL(fileURLWithPath: original).resolvingSymlinksInPath().path)
            }
        } catch let problem as FinderAlias.Problem {
            throw ToolError.aliasNotFollowed(problem)
        }
    }

    func existing(_ raw: String, directories: Bool) throws -> String {
        let path = try followed(UserHome.expandingTilde(in: raw))
        guard path.hasPrefix("/") else { throw ToolError.notAbsolutePath(raw) }
        let resolved = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        guard folders.contains(resolved) else {
            throw ToolError.outsideChosenFolders(folders.refusal(path: resolved, prefix: "mail"))
        }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) else {
            throw ToolError.attachmentMissing(raw)
        }
        guard directories || !isDirectory.boolValue else { throw ToolError.attachmentIsFolder(raw) }
        return path
    }

    func regularFiles(_ requested: [String]) throws -> [String] {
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

    static func stagingURL(for name: String, in folder: URL) -> URL {
        let ending = URL(fileURLWithPath: safeName(name)).pathExtension
        let usable = ending.count <= 16 && ending.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
        return folder.appendingPathComponent(
            ".mail-attachment-\(UUID().uuidString)" + (usable && !ending.isEmpty ? "." + ending : ""),
            isDirectory: false)
    }

    static func settle(_ staged: URL, as name: String) throws -> (url: URL, byteCount: Int) {
        defer { try? FileManager.default.removeItem(at: staged) }
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: staged.path),
            attributes[.type] as? FileAttributeType == .typeRegular,
            let byteCount = attributes[.size] as? Int
        else { throw ToolError.attachmentNotSaved }
        let wanted = safeName(name)
        let folder = staged.deletingLastPathComponent()
        for number in 1...Configuration.attachmentNumberLimit {
            let target = folder.appendingPathComponent(numbered(wanted, number), isDirectory: false)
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
