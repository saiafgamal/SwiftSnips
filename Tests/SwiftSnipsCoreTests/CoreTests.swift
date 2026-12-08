import Foundation
import Testing
@testable import SwiftSnipsCore

@Suite struct CoreTests {
    @Test func testDuplicateTriggersAndMissingVariablesAreRejected() {
        #expect(throws: (any Error).self) { try LibraryValidation.validate([
            .init(trigger: "/x", replacement: "one"), .init(trigger: "/x", replacement: "two")
        ]) }
        #expect(throws: (any Error).self) { try LibraryValidation.validate([.init(trigger: "/x", replacement: "{{missing}}")]) }
    }

    @Test func testMatcherHandlesBackspaceResetDisabledAndCase() {
        let match = Snippet(trigger: "/em", replacement: "hello")
        let matcher = Typist(snippets: [match, .init(trigger: "/off", replacement: "no", enabled: false)])
        #expect(matcher.append("a long unrelated prefix ") == nil)
        #expect(matcher.append("/eX") == nil)
        matcher.backspace()
        #expect(matcher.append("m")?.id == match.id)
        #expect(matcher.append("/off") == nil)
        #expect(matcher.append("/EM") == nil)
        #expect(matcher.append("/e") == nil)
        matcher.reset()
        #expect(matcher.append("m") == nil)
        #expect(matcher.append("/em")?.id == match.id)
    }

    @Test func testMatcherUsesUnicodeCharacters() {
        let snippet = Snippet(trigger: "/تاريخ", replacement: "اليوم")
        let matcher = Typist(snippets: [snippet])
        for character in "/تاري" { #expect(matcher.append(String(character)) == nil) }
        #expect(matcher.append("خ")?.id == snippet.id)
    }

    @Test func testShellContentCannotRunOrMatch() throws {
        let snippet = Snippet(trigger: "/run", replacement: "{{output}}", variables: [
            .init(name: "output", kind: .shell, value: "touch /tmp/should-not-exist")
        ])
        #expect(throws: (any Error).self) { try TemplateRenderer.render(snippet) }
        let matcher = Typist(snippets: [snippet])
        #expect(matcher.append("/run") == nil)
    }

    @Test func testLiteralShellLookingTextStaysLiteral() throws {
        let text = "$(whoami); `id` <script>alert(1)</script> مرحباً"
        #expect(try TemplateRenderer.render(.init(trigger: "/text", replacement: text)) == text)
    }

    @Test func testDateUsesEspansoStyleStrftime() throws {
        let date = try #require(Calendar.current.date(from: DateComponents(year: 2026, month: 9, day: 6, hour: 12)))
        #expect(try TemplateRenderer.formatDate(date, format: "%Y-%m-%d") == "2026-09-06")
        #expect(try TemplateRenderer.formatDate(date, format: "%m/%d/%Y") == "09/06/2026")
    }

    @Test func testPrivateSaveAndReadback() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = LibraryStore(folder: folder)
        let snippet = Snippet(trigger: "/text", replacement: "مرحبا 👋\nSecond line")
        try store.save(.init(snippets: [snippet]))
        #expect(try store.load().snippets == [snippet])
        #expect((try FileManager.default.attributesOfItem(atPath: store.file.path)[.posixPermissions] as? NSNumber)?.intValue == 0o600)
        #expect((try FileManager.default.attributesOfItem(atPath: folder.path)[.posixPermissions] as? NSNumber)?.intValue == 0o700)
    }
}
