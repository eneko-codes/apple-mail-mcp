import Foundation
import Testing

@testable import MailMCPCore

@Suite("Release")
struct ReleaseTests {

    /// Derived from this file's own path: SwiftPM makes no promise about the working
    /// directory a test runs in.
    private let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private func text(_ path: String) throws -> String {
        try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }

    private func manifest() throws -> [String: Any] {
        let data = try Data(contentsOf: root.appendingPathComponent("extension/manifest.json"))
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    /// The server is built from the system's own frameworks and nothing else. A dependency
    /// is a decision for the owner, so adding one has to break this test first.
    @Test("The package declares no third-party dependency")
    func noDependencies() throws {
        let package = try text("Package.swift")
        #expect(!package.contains(".package("), "Package.swift declares a dependency")
        #expect(!package.contains(".product("))
    }

    /// The installer keys on the manifest version alone, so a build whose three version
    /// strings disagree describes a build nobody has.
    @Test("The manifest, the server constant and Info.plist carry the same version")
    func versionsAgree() throws {
        let plistData = try Data(contentsOf: root.appendingPathComponent("Resources/Info.plist"))
        let plist = try #require(
            try PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any])
        #expect(try manifest()["version"] as? String == MailMCPServer.version)
        #expect(plist["CFBundleShortVersionString"] as? String == MailMCPServer.version)
    }

    /// A tool missing from the manifest has no permission switch at all, and the manifest
    /// is read before the server has ever run.
    @Test("The manifest lists exactly the tools the server offers")
    func manifestListsEveryTool() throws {
        let listed = try #require(try manifest()["tools"] as? [[String: Any]])
        #expect(listed.compactMap { $0["name"] as? String } == ToolCatalog.all().map(\.name))
        for tool in listed {
            #expect((tool["description"] as? String)?.isEmpty == false)
        }
    }

    /// The README is static text and cannot take a figure from a constant, so this holds
    /// the bounds it states to the ones the code enforces.
    @Test("The README states the sizes and times the server enforces")
    func readmeStatesTheBounds() throws {
        let readme = try text("README.md")
        let scanSeconds = Configuration.scanTimeLimit.components.seconds
        #expect(readme.contains("no more than \(Configuration.scanCeiling) messages, for no longer than \(scanSeconds) seconds"))
        #expect(readme.contains("\(Configuration.scanCeiling) messages across every mailbox the query opens"))
        #expect(readme.contains("and \(scanSeconds) seconds"))
        #expect(readme.contains("after \(Configuration.callTimeLimit.components.seconds) seconds the call ends"))
    }
}
