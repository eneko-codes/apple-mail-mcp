import Foundation
import Testing

@testable import MailMCPCore

@Suite("Release")
struct ReleaseTests {

    private let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private func text(_ path: String) throws -> String {
        try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }

    private func manifest() throws -> [String: Any] {
        let data = try Data(contentsOf: root.appendingPathComponent("extension/manifest.json"))
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    @Test("The package declares no third-party dependency")
    func noDependencies() throws {
        let package = try text("Package.swift")
        #expect(!package.contains(".package("), "Package.swift declares a dependency")
        #expect(!package.contains(".product("))
    }

    @Test("The manifest, the server constant and Info.plist carry the same version")
    func versionsAgree() throws {
        let plistData = try Data(contentsOf: root.appendingPathComponent("Resources/Info.plist"))
        let plist = try #require(
            try PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any])
        #expect(try manifest()["version"] as? String == MailMCPServer.version)
        #expect(plist["CFBundleShortVersionString"] as? String == MailMCPServer.version)
    }

    @Test("The manifest lists exactly the tools the server offers, each with the first paragraph of its description")
    func manifestListsEveryTool() throws {
        let listed = try #require(try manifest()["tools"] as? [[String: Any]])
        #expect(listed.compactMap { $0["name"] as? String } == ToolCatalog.all().map(\.name))
        for (entry, tool) in zip(listed, ToolCatalog.all()) {
            let first = try #require(tool.description?.components(separatedBy: "\n\n").first)
            #expect(entry["description"] as? String == first, "\(tool.name)")
        }
    }

    @Test("The README's tool table quotes the first paragraph of every tool's description")
    func readmeQuotesTheDescriptions() throws {
        let readme = try text("README.md")
        for tool in ToolCatalog.all() {
            let first = try #require(tool.description?.components(separatedBy: "\n\n").first)
            #expect(readme.contains("| `\(tool.name)` | \(first) |\n"), "\(tool.name)")
        }
    }

    @Test("The README and the manifest state the sizes and times the server enforces")
    func readmeStatesTheBounds() throws {
        let readme = try text("README.md")
        #expect(readme.contains("for no longer than \(Configuration.readTimeLimit.components.seconds) seconds"))
        #expect(readme.contains("Reading a row costs Mail \(Configuration.eventsPerSearchRow) Apple events"))
        #expect(readme.contains("A receipt lists up to \(Configuration.receiptNames) names"))
        #expect(readme.contains("for at most \(Configuration.settleLimit.components.seconds) seconds"))
        let long = try #require(try manifest()["long_description"] as? String)
        #expect(long.contains("after \(Configuration.callTimeLimit.components.seconds) seconds"))
    }

    @Test("The manifest's long description names only tools the server offers")
    func longDescriptionNamesRealTools() throws {
        let long = try #require(try manifest()["long_description"] as? String)
        let offered = Set(ToolCatalog.all().map(\.name))
        let named = long.split(whereSeparator: { !($0.isLetter || $0 == "_") }).map(String.init).filter { $0.hasPrefix("mail_") }
        for name in named { #expect(offered.contains(name), "\(name)") }
    }

    @Test("The bundle identifier matches the one pack.sh signs with")
    func bundleIdentifierIsPinned() throws {
        let plistData = try Data(contentsOf: root.appendingPathComponent("Resources/Info.plist"))
        let plist = try #require(try PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any])
        #expect(plist["CFBundleIdentifier"] as? String == "codes.eneko.\(MailMCPServer.name)")
        #expect(plist["CFBundleName"] as? String == MailMCPServer.name)
        let script = try text("scripts/pack.sh")
        #expect(script.contains("--identifier \"codes.eneko.$NAME\""))
        #expect(script.contains("NAME=\"\(MailMCPServer.name)\""))
    }

    @Test("The entitlements are the App Sandbox, Apple events to Mail, Downloads, three folders to read and the log folder, and no folder beside them")
    func entitlementsAreExact() throws {
        let data = try Data(contentsOf: root.appendingPathComponent("Resources/entitlements.plist"))
        let entitlements = try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        #expect(
            Set(entitlements.keys) == [
                "com.apple.security.app-sandbox", "com.apple.security.automation.apple-events",
                "com.apple.security.temporary-exception.apple-events", "com.apple.security.files.downloads.read-write",
                "com.apple.security.temporary-exception.files.home-relative-path.read-only",
                "com.apple.security.temporary-exception.files.home-relative-path.read-write",
            ])
        #expect(entitlements["com.apple.security.temporary-exception.apple-events"] as? [String] == ["com.apple.mail"])
        #expect(
            entitlements["com.apple.security.temporary-exception.files.home-relative-path.read-only"] as? [String]
                == ["/Desktop/", "/Documents/", "/Code/"])
        #expect(
            entitlements["com.apple.security.temporary-exception.files.home-relative-path.read-write"] as? [String]
                == ["/Library/Logs/codes.eneko.mcp/"])
    }

    @Test("The Info.plist says why each folder is touched")
    func usageDescriptions() throws {
        let plistData = try Data(contentsOf: root.appendingPathComponent("Resources/Info.plist"))
        let plist = try #require(try PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any])
        for key in [
            "NSAppleEventsUsageDescription", "NSDesktopFolderUsageDescription", "NSDocumentsFolderUsageDescription",
            "NSDownloadsFolderUsageDescription",
        ] {
            #expect((plist[key] as? String)?.isEmpty == false, "\(key)")
        }
        #expect(plist["NSAppDataUsageDescription"] == nil)
    }
}
