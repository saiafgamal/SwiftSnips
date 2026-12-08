import Foundation
@testable import SwiftSnipsCore

// `#expect` cannot call mutating methods on a value. These reference wrappers let a test
// assert on each step of a state machine in one line.

final class Typist {
    private var matcher: TriggerMatcher
    init(snippets: [Snippet]) { matcher = TriggerMatcher(snippets: snippets) }
    func append(_ text: String) -> Snippet? { matcher.append(text) }
    func backspace() { matcher.backspace() }
    func reset() { matcher.reset() }
}

final class Gate<Event> {
    private var gate = ExpansionGate<Event>()
    var isExpanding: Bool { gate.isExpanding }
    func invalidate() { gate.invalidate() }
    func begin() -> UInt64? { gate.begin() }
    func isCurrent(_ token: UInt64) -> Bool { gate.isCurrent(token) }
    func hold(_ event: Event) -> Bool { gate.hold(event) }
    func finish(_ token: UInt64) -> [Event]? { gate.finish(token) }
    func abandon() -> [Event] { gate.abandon() }
}
