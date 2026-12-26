import Foundation
import Testing
@testable import SwiftSnipsCore

@Suite struct ListenerStatusTests {
    @Test func everyCombinationOfConditionsHasOneStatus() {
        for wants in [false, true] {
            for granted in [false, true] {
                for secure in [false, true] {
                    for tap in [TapState.detached, .attached, .failed] {
                        let conditions = ListenerConditions(wantsExpansion: wants, accessibilityGranted: granted,
                                                            secureInputActive: secure, tap: tap)
                        let expected: ListenerStatus = !granted ? .permissionNeeded
                            : !wants ? .paused
                            : secure ? .secureInput
                            : tap == .attached ? .ready : .listenerUnavailable
                        #expect(ListenerStatus(conditions) == expected)
                        #expect(conditions.shouldAttachTap == (wants && granted))
                    }
                }
            }
        }
    }

    @Test func intentSurvivesMissingPermission() {
        var conditions = ListenerConditions(wantsExpansion: true, accessibilityGranted: false)
        #expect(ListenerStatus(conditions) == .permissionNeeded)
        #expect(!conditions.shouldAttachTap)
        conditions.accessibilityGranted = true
        #expect(conditions.shouldAttachTap)
        conditions.tap = .attached
        #expect(ListenerStatus(conditions) == .ready)
    }

    @Test func failedExpansionDoesNotChangeListenerStatus() {
        let ready = ListenerStatus(.init(wantsExpansion: true, accessibilityGranted: true, tap: .attached))
        #expect(ready == .ready)
        let blocked = ExpansionOutcome.blocked(trigger: "/x")
        #expect(ready.detail(wantsExpansion: true, lastOutcome: blocked) == blocked.summary)
        #expect(ready.detail(wantsExpansion: true, lastOutcome: nil) == "Expands your shortcuts in other apps.")
        // An outcome is shown only while the listener is ready.
        #expect(!ListenerStatus.paused.detail(wantsExpansion: false, lastOutcome: blocked).contains("/x"))
    }

    @Test func statusCodesAndTitlesAreStable() {
        #expect(ListenerStatus.allCases.map(\.rawValue) ==
                ["permissionNeeded", "paused", "secureInput", "listenerUnavailable", "ready"])
        #expect(ListenerStatus.allCases.map(\.title) ==
                ["Permission needed", "Paused", "Secure Input", "Listener unavailable", "Ready"])
        #expect(ListenerStatus.allCases.filter(\.needsAttention) == [.permissionNeeded, .listenerUnavailable])
        #expect(ExpansionOutcome.failed(trigger: "/x", reason: "secret").code == "failed")
    }

    @Test func secureInputDetailNamesOwningAppWhenKnown() {
        let generic = ListenerStatus.secureInput.detail(wantsExpansion: true, lastOutcome: nil)
        #expect(generic.contains("sensitive field"))
        let named = ListenerStatus.secureInput.detail(wantsExpansion: true, lastOutcome: nil, secureInputApp: "Google Chrome")
        #expect(named.contains("Google Chrome"))
    }
}

@Suite struct ExpansionGateTests {
    @Test func holdsInputOnlyWhileExpandingAndReplaysInOrder() throws {
        let gate = Gate<String>()
        #expect(!gate.hold("early"))
        gate.invalidate()
        let token = try #require(gate.begin())
        #expect(gate.isExpanding)
        #expect(gate.isCurrent(token))
        #expect(gate.hold("a"))
        #expect(gate.hold("b"))
        #expect(gate.finish(token) == ["a", "b"])
        #expect(!gate.isExpanding)
        #expect(!gate.hold("late"))
    }

    @Test func secondExpansionCannotStartUntilTheFirstFinishes() throws {
        let gate = Gate<Int>()
        let first = try #require(gate.begin())
        #expect(gate.begin() == nil)
        #expect(gate.finish(first) == [])
        #expect(gate.begin() != nil)
    }

    @Test func invalidationMakesTheExpansionStaleButKeepsHeldInput() throws {
        let gate = Gate<Int>()
        let token = try #require(gate.begin())
        #expect(gate.hold(1))
        gate.invalidate()
        #expect(!gate.isCurrent(token))
        #expect(gate.isExpanding)
        #expect(gate.hold(2))
        #expect(gate.finish(token) == [1, 2])
    }

    @Test func aStaleTokenCannotReleaseALaterExpansion() throws {
        let gate = Gate<Int>()
        let first = try #require(gate.begin())
        #expect(gate.finish(first) == [])
        #expect(gate.finish(first) == nil)
        gate.invalidate()
        let second = try #require(gate.begin())
        #expect(second != first)
        #expect(gate.hold(7))
        #expect(gate.finish(first) == nil)
        #expect(!gate.isCurrent(first))
        #expect(gate.isExpanding)
        #expect(gate.finish(second) == [7])
    }
}

extension ExpansionGateTests {
    @Test func abandoningReturnsHeldInputAndLocksOutTheOwner() throws {
        let gate = Gate<Int>()
        #expect(gate.abandon() == [])
        let token = try #require(gate.begin())
        #expect(gate.hold(1))
        #expect(gate.abandon() == [1])
        #expect(!gate.isExpanding)
        #expect(gate.finish(token) == nil)
    }
}

@Suite struct LibrarySessionTests {
    let one = Snippet(trigger: "/one", replacement: "First")
    let two = Snippet(trigger: "/two", replacement: "Second مرحبا")

    @Test func editorStatusFollowsDraftSaveAndFurtherEdits() {
        var session = LibrarySession(snippets: [one, two])
        #expect(session.selectedID == one.id)
        #expect(session.status(of: one.id) == .clean)

        var edited = one
        edited.replacement = "Changed"
        session.edit(edited)
        #expect(session.status(of: one.id) == .unsaved)
        #expect(session.working(one.id) == edited)
        #expect(session.saved(one.id) == one)
        #expect(session.hasUnsavedChanges)

        #expect(session.proposed(.save(one.id)) == [edited, two])
        session.commit(.save(one.id))
        #expect(session.status(of: one.id) == .saved)
        #expect(session.snippets == [edited, two])
        #expect(!session.hasUnsavedChanges)

        edited.replacement = "Changed again"
        session.edit(edited)
        #expect(session.status(of: one.id) == .unsaved)
    }

    @Test func editingBackToTheSavedTextClearsTheDraft() {
        var session = LibrarySession(snippets: [one])
        var edited = one
        edited.trigger = "/uno"
        session.edit(edited)
        #expect(session.hasUnsavedChanges)
        session.edit(one)
        #expect(!session.hasUnsavedChanges)
        #expect(session.status(of: one.id) == .clean)
    }

    @Test func aFailedSaveKeepsTheDraft() {
        var session = LibrarySession(snippets: [one, two])
        var edited = one
        edited.trigger = two.trigger
        session.edit(edited)
        // The app writes `proposed` first and commits only on success. Here the write is rejected.
        #expect(throws: (any Error).self) { try LibraryValidation.validate(session.proposed(.save(one.id))) }
        #expect(session.snippets == [one, two])
        #expect(session.working(one.id) == edited)
        #expect(session.status(of: one.id) == .unsaved)
    }

    @Test func draftsSurviveSelectionAndSearchChanges() {
        var session = LibrarySession(snippets: [one, two])
        var edited = one
        edited.replacement = "Draft"
        session.edit(edited)
        session.select(two.id)
        session.setSearch("zzz")
        #expect(session.visible.isEmpty)
        #expect(session.selectedID == nil)
        session.setSearch("")
        session.select(one.id)
        #expect(session.working(one.id) == edited)
    }

    @Test func searchMatchesTriggerOrReplacementAndKeepsAVisibleSelection() {
        var session = LibrarySession(snippets: [one, two])
        session.setSearch("مرحبا")
        #expect(session.visible == [two])
        #expect(session.selectedID == two.id)
        session.setSearch("/O")
        #expect(session.visible == [one])
        #expect(session.selectedID == one.id)
        session.setSearch("")
        #expect(session.selectedID == one.id)
    }

    @Test func selectionIgnoresUnknownSnippets() {
        var session = LibrarySession(snippets: [one])
        session.select(UUID())
        #expect(session.selectedID == one.id)
    }

    @Test func addingSelectsTheNewSnippetAndClearsSearch() {
        var session = LibrarySession(snippets: [one, Snippet(trigger: "/new1", replacement: "x")])
        session.setSearch("one")
        let added = session.newSnippet()
        #expect(added.trigger == "/new2")
        session.commit(.add(added))
        #expect(session.snippets.last == added)
        #expect(session.selectedID == added.id)
        #expect(!session.isSearching)
    }

    @Test func deletingRemovesTheDraftAndSelectsAVisibleNeighbour() {
        var session = LibrarySession(snippets: [one, two])
        var edited = one
        edited.replacement = "Draft"
        session.edit(edited)
        #expect(session.proposed(.delete(one.id)) == [two])
        session.commit(.delete(one.id))
        #expect(session.snippets == [two])
        #expect(!session.hasUnsavedChanges)
        #expect(session.selectedID == two.id)
        session.commit(.delete(two.id))
        #expect(session.selectedID == nil)
    }

    @Test func deletingAnUnselectedSnippetKeepsTheSelection() {
        var session = LibrarySession(snippets: [one, two])
        session.commit(.delete(two.id))
        #expect(session.selectedID == one.id)
    }

    @Test func filterNarrowsVisibleSnippetsAndResetsUnsavedFilterWhenEmpty() {
        let disabled = Snippet(trigger: "/off", replacement: "Off", enabled: false)
        let shell = Snippet(trigger: "/sh", replacement: "{{x}}", variables: [.init(name: "x", kind: .shell, value: "id")])
        var session = LibrarySession(snippets: [one, disabled, shell])
        #expect(session.activeCount == 1)
        #expect(session.inactiveCount == 2)

        session.setFilter(.inactive)
        #expect(session.visible == [disabled, shell])
        #expect(session.selectedID == disabled.id)

        session.setFilter(.active)
        #expect(session.visible == [one])
        #expect(session.selectedID == one.id)

        var edited = one
        edited.replacement = "Updated"
        session.edit(edited)
        session.setFilter(.unsaved)
        #expect(session.visible == [one])
        #expect(session.unsavedCount == 1)

        session.commit(.save(one.id))
        #expect(session.filter == .all)
        #expect(session.selectedID == one.id)
    }

    @Test func discardingDraftRevertsEditsAndExitsEmptyUnsavedFilter() {
        var session = LibrarySession(snippets: [one, two])
        var edited = one
        edited.replacement = "Temporary"
        session.edit(edited)
        session.setFilter(.unsaved)
        #expect(session.visible == [one])

        session.discardDraft(one.id)
        #expect(!session.hasUnsavedChanges)
        #expect(session.working(one.id) == one)
        #expect(session.status(of: one.id) == .clean)
        #expect(session.filter == .all)
    }

    @Test func duplicatingGeneratesUniqueTriggersAndResetsFilter() throws {
        var session = LibrarySession(snippets: [one, Snippet(trigger: "/one-copy", replacement: "Old")])
        session.setFilter(.inactive)
        let copy = try #require(session.duplicatedSnippet(from: one.id))
        #expect(copy.id != one.id)
        #expect(copy.trigger == "/one-copy2")
        #expect(copy.replacement == one.replacement)

        session.commit(.add(copy))
        #expect(session.filter == .all)
        #expect(session.selectedID == copy.id)
    }

    @Test func selectAdjacentStepsThroughVisibleSnippetsAndClamps() {
        let three = Snippet(trigger: "/three", replacement: "Third")
        var session = LibrarySession(snippets: [one, two, three])
        #expect(session.selectedID == one.id)
        session.selectAdjacent(offset: -1)
        #expect(session.selectedID == one.id)
        session.selectAdjacent(offset: 1)
        #expect(session.selectedID == two.id)
        session.selectAdjacent(offset: 1)
        #expect(session.selectedID == three.id)
        session.selectAdjacent(offset: 1)
        #expect(session.selectedID == three.id)
    }

    @Test func validationErrorFlagsInvalidDraftsLive() {
        var session = LibrarySession(snippets: [one, two])
        #expect(session.validationError(for: one.id) == nil)
        #expect(!session.canSave(one.id))

        var duplicate = one
        duplicate.trigger = two.trigger
        session.edit(duplicate)
        #expect(session.validationError(for: one.id)?.contains("Duplicate trigger") == true)
        #expect(!session.canSave(one.id))

        duplicate.trigger = "/one-updated"
        session.edit(duplicate)
        #expect(session.validationError(for: one.id) == nil)
        #expect(session.canSave(one.id))
    }
}

@Suite struct SnippetAvailabilityTests {
    @Test func legacyShellSnippetsAreBlockedWhateverEnabledSays() {
        let shell = SnippetVariable(name: "out", kind: .shell, value: "id")
        #expect(Snippet(trigger: "/a", replacement: "x").availability == .active)
        #expect(Snippet(trigger: "/a", replacement: "x", enabled: false).availability == .disabled)
        #expect(Snippet(trigger: "/a", replacement: "{{out}}", variables: [shell]).availability == .blockedLegacyShell)
        #expect(Snippet(trigger: "/a", replacement: "{{out}}", variables: [shell], enabled: false).availability == .blockedLegacyShell)
    }

    @Test func suffixMatcherPicksLongestActiveTrigger() {
        let short = Snippet(trigger: "/e", replacement: "short")
        let long = Snippet(trigger: "/em", replacement: "long")
        let disabled = Snippet(trigger: "/email", replacement: "off", enabled: false)
        let all = [short, long, disabled]
        #expect(TriggerMatcher.matchSuffix(in: "hello /em", snippets: all)?.id == long.id)
        #expect(TriggerMatcher.matchSuffix(in: "hello /email", snippets: all) == nil)
        #expect(TriggerMatcher.matchSuffix(in: "", snippets: all) == nil)
    }
}

@Suite struct ExpansionPlanTests {
    @Test func suppressesFinalKeyAndLeavesBarrierBeforePaste() {
        let plan = ExpansionPlan(triggerLength: 3, triggeringKeyCharacters: 1, canSuppressTriggeringKey: true, hasReplacement: true)
        #expect(plan.suppressTriggeringKey)
        #expect(plan.backspaces == 2)
        #expect(plan.preBackspaceMilliseconds > 0)
        #expect(plan.beforePasteMilliseconds >= 50)
        #expect(plan.afterPasteMilliseconds >= 50)
    }

    @Test func singleCharTriggerNeedsZeroBackspacesWhenSuppressed() {
        let plan = ExpansionPlan(triggerLength: 1, triggeringKeyCharacters: 1, canSuppressTriggeringKey: true, hasReplacement: true)
        #expect(plan.suppressTriggeringKey)
        #expect(plan.backspaces == 0)
        #expect(plan.preBackspaceMilliseconds == 0)
        #expect(plan.beforePasteMilliseconds > 0)
    }

    @Test func unsuppressedTriggerDeletesFullTriggerLengthWithExtraSettle() {
        let plan = ExpansionPlan(triggerLength: 3, triggeringKeyCharacters: 1, canSuppressTriggeringKey: false, hasReplacement: true)
        #expect(!plan.suppressTriggeringKey)
        #expect(plan.backspaces == 3)
        #expect(plan.preBackspaceMilliseconds >= 20)
        #expect(plan.beforePasteMilliseconds >= 50)
    }

    @Test func emptyReplacementSkipsPasteBarrier() {
        let plan = ExpansionPlan(triggerLength: 4, triggeringKeyCharacters: 1, canSuppressTriggeringKey: true, hasReplacement: false)
        #expect(plan.backspaces == 3)
        #expect(plan.beforePasteMilliseconds == 0)
    }
}
