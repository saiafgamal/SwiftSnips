import AppKit

/// Borrows the system clipboard for a paste and gives it back afterwards.
/// Consecutive expansions share the original clipboard until the last paste settles.
@MainActor
final class ClipboardLease {
    private typealias Snapshot = [[(NSPasteboard.PasteboardType, Data)]]

    private enum State {
        case idle
        /// `changeCount` identifies our own write. Any other value means another app or the
        /// user has replaced the clipboard, and the original must not be put back over it.
        case leased(original: Snapshot, changeCount: Int, restoration: Task<Void, Never>?)
    }

    private var state: State = .idle

    func write(_ text: String) throws {
        let board = NSPasteboard.general
        let original: Snapshot
        if case .leased(let kept, let changeCount, let restoration) = state {
            restoration?.cancel()
            state = .idle
            original = board.changeCount == changeCount ? kept : try snapshot(board)
        } else {
            original = try snapshot(board)
        }
        board.clearContents()
        board.setString(text, forType: .string)
        // Advisory only: other apps with clipboard access can still read a lease.
        board.setData(Data(), forType: .init("org.nspasteboard.TransientType"))
        board.setData(Data(), forType: .init("org.nspasteboard.ConcealedType"))
        state = .leased(original: original, changeCount: board.changeCount, restoration: nil)
    }

    func restoreAfterPaste() {
        guard case .leased(let original, let changeCount, let restoration) = state else { return }
        restoration?.cancel()
        state = .leased(original: original, changeCount: changeCount, restoration: Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(450)) } catch { return }
            self?.restoreNow()
        })
    }

    func restoreNow() {
        guard case .leased(let original, let changeCount, let restoration) = state else { return }
        restoration?.cancel()
        state = .idle
        let board = NSPasteboard.general
        guard board.changeCount == changeCount else { return }
        board.clearContents()
        board.writeObjects(original.map { entries in
            let item = NSPasteboardItem()
            for (type, data) in entries { item.setData(data, forType: type) }
            return item
        })
    }

    private func snapshot(_ board: NSPasteboard) throws -> Snapshot {
        var total = 0
        var snapshot: Snapshot = []
        for item in board.pasteboardItems ?? [] {
            var entries: [(NSPasteboard.PasteboardType, Data)] = []
            for type in item.types {
                guard let data = item.data(forType: type) else { continue }
                total += data.count
                guard total <= 16_000_000 else {
                    throw NSError(domain: "SwiftSnips", code: 1, userInfo: [NSLocalizedDescriptionKey: "The clipboard is too large to preserve safely. Copy a smaller item and try again."])
                }
                entries.append((type, data))
            }
            snapshot.append(entries)
        }
        return snapshot
    }
}
