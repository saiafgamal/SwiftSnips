import Foundation
import Testing
import Darwin
@testable import SwiftSnipsCore

@Suite struct SecurityTests {
    func withFolder(_ body: (URL, LibraryStore) throws -> Void) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = LibraryStore(folder: folder)
        _ = try store.load()
        try body(folder, store)
    }

    @Test func testSymlinkLibraryCannotReadOrOverwriteTarget() throws {
        try withFolder { folder, store in
            let victim = folder.appendingPathComponent("unrelated.txt")
            let data = Data("do not change".utf8)
            try data.write(to: victim)
            try FileManager.default.createSymbolicLink(at: store.file, withDestinationURL: victim)
            #expect(throws: (any Error).self) { try store.load() }
            #expect(throws: (any Error).self) { try store.save(.init(snippets: [])) }
            #expect(try Data(contentsOf: victim) == data)
        }
    }

    @Test func testHardLinkedLibraryIsRejected() throws {
        try withFolder { folder, store in
            let victim = folder.appendingPathComponent("other.json")
            try Data("{}".utf8).write(to: victim)
            #expect(link(victim.path, store.file.path) == 0)
            #expect(throws: (any Error).self) { try store.load() }
            #expect(throws: (any Error).self) { try store.save(.init(snippets: [])) }
        }
    }

    @Test func testFIFOIsRejectedWithoutBlocking() throws {
        try withFolder { _, store in
            #expect(mkfifo(store.file.path, 0o600) == 0)
            let start = Date()
            #expect(throws: (any Error).self) { try store.load() }
            #expect(Date().timeIntervalSince(start) < 0.5)
        }
    }

    @Test func testOversizedFileIsRejectedBeforeDecode() throws {
        try withFolder { _, store in
            FileManager.default.createFile(atPath: store.file.path, contents: Data())
            let handle = try FileHandle(forWritingTo: store.file)
            try handle.truncate(atOffset: 8_000_001)
            try handle.close()
            #expect(throws: (any Error).self) { try store.load() }
        }
    }

    @Test func testSymlinkDirectoryAndBackupsAreRejected() throws {
        try withFolder { folder, store in
            let redirected = folder.appendingPathComponent("redirected")
            try FileManager.default.createSymbolicLink(at: redirected, withDestinationURL: folder)
            #expect(throws: (any Error).self) { try LibraryStore(folder: redirected).load() }
            try store.save(.init(snippets: []))
            let backups = folder.appendingPathComponent("Backups")
            try FileManager.default.createSymbolicLink(at: backups, withDestinationURL: folder)
            #expect(throws: (any Error).self) { try store.save(.init(snippets: [])) }
        }
    }

    @Test func testDiagnosticSymlinkCannotOverwriteUnrelatedFile() throws {
        try withFolder { folder, store in
            let victim = folder.appendingPathComponent("unrelated.txt")
            try Data("safe".utf8).write(to: victim)
            try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("health.json"), withDestinationURL: victim)
            #expect(throws: (any Error).self) { try store.saveDiagnostics(Data("{}".utf8)) }
            #expect(try String(contentsOf: victim, encoding: .utf8) == "safe")
        }
    }

    @Test func testControlCharacterPayloadsAndTriggersAreRejected() {
        for character in ["\u{0}", "\u{1B}", "\u{7F}"] {
            #expect(throws: (any Error).self) { try LibraryValidation.validate([.init(trigger: "/x", replacement: "text" + character)]) }
        }
        #expect(throws: (any Error).self) { try LibraryValidation.validate([.init(trigger: "/x\t", replacement: "text")]) }
        #expect(throws: Never.self) { try LibraryValidation.validate([.init(trigger: "/x", replacement: "العربية\nSecond\tline")]) }
    }

    @Test func testTerminalsBlockAutomaticCommandSubmission() {
        for app in ["com.apple.Terminal", "dev.warp.Warp-Stable", "com.googlecode.iterm2", "com.mitchellh.ghostty"] {
            #expect(!ExpansionPolicy.allows("echo harmless\n", in: app))
            #expect(!ExpansionPolicy.allows("text\r", in: app))
            #expect(!ExpansionPolicy.allows("text\t", in: app))
            #expect(ExpansionPolicy.allows("plain text", in: app))
        }
        #expect(ExpansionPolicy.allows("First\nSecond", in: "com.apple.TextEdit"))
    }

    @Test func testRenderedControlsAreBlockedInEveryApp() throws {
        for control in ["\u{0}", "\u{1B}", "\u{7F}", "\u{85}", "\u{9B}"] {
            #expect(!ExpansionPolicy.allows("text" + control, in: "com.apple.TextEdit"))
            #expect(!ExpansionPolicy.allows(control, in: nil))
        }
        let snippet = Snippet(trigger: "/date", replacement: "{{date}}", variables: [
            .init(name: "date", kind: .date, value: "%Y\u{1B}")
        ])
        #expect(!ExpansionPolicy.allows(try TemplateRenderer.render(snippet), in: "com.apple.TextEdit"))
        #expect(ExpansionPolicy.allows("العربية\u{200D}\nSecond\tline", in: "com.apple.TextEdit"))
        #expect(!ExpansionPolicy.allows("text\u{2028}", in: "com.apple.Terminal"))
    }

    @Test func testVariableAndLibraryCountsAreBounded() {
        let variables = (0..<17).map { SnippetVariable(name: "v\($0)", kind: .date, value: "%Y") }
        #expect(throws: (any Error).self) { try LibraryValidation.validate([.init(trigger: "/x", replacement: "text", variables: variables)]) }
        #expect(throws: (any Error).self) { try LibraryValidation.validate((0..<5_001).map { .init(trigger: "/\($0)", replacement: "x") }) }
        #expect(throws: (any Error).self) { try LibraryValidation.validate([.init(trigger: "/x", replacement: "{{date}}", variables: [
            .init(name: "date", kind: .date, value: String(repeating: "a", count: 8_193))
        ])]) }
    }

    @Test func testLegacyShellLibraryRoundTripsButCannotExecute() throws {
        try withFolder { _, store in
            let snippet = Snippet(trigger: "/shell", replacement: "{{out}}", variables: [
                .init(name: "out", kind: .shell, value: "arbitrary command")
            ])
            try store.save(.init(snippets: [snippet]))
            let loaded = try store.load().snippets
            #expect(loaded == [snippet])
            let matcher = Typist(snippets: loaded)
            #expect(matcher.append("/shell") == nil)
            #expect(throws: (any Error).self) { try TemplateRenderer.render(loaded[0]) }
        }
    }
}
