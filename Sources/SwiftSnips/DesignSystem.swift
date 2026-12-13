import AppKit
import SwiftUI

/// Calibrated physical surface system for Light and Dark macOS appearances.
/// Four clear elevation levels: Canvas -> Floating Card -> Inset Well -> Raised Keycap.
enum Surface {
    static func canvas(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.082, green: 0.082, blue: 0.092)
            : Color(red: 0.949, green: 0.949, blue: 0.960)
    }

    static func card(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.114, green: 0.114, blue: 0.128)
            : Color.white
    }

    static func cardFooter(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.098, green: 0.098, blue: 0.110)
            : Color(red: 0.978, green: 0.978, blue: 0.985)
    }

    static func well(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.075, green: 0.075, blue: 0.086)
            : Color(red: 0.965, green: 0.965, blue: 0.974)
    }

    static func pill(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.055)
            : Color.black.opacity(0.045)
    }

    static func hover(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.075)
            : Color.black.opacity(0.055)
    }

    static func selectedRow(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.145, green: 0.145, blue: 0.165)
            : Color.white
    }

    static func border(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.085)
            : Color.black.opacity(0.085)
    }

    static func subtleBorder(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.055)
            : Color.black.opacity(0.06)
    }

    static func topHighlight(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.06)
            : Color.white.opacity(0.9)
    }

    static func cardShadow(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.black.opacity(0.42)
            : Color.black.opacity(0.065)
    }

    static func keycapFill(_ scheme: ColorScheme, active: Bool) -> Color {
        if active {
            return scheme == .dark ? Color.accentColor.opacity(0.24) : Color.accentColor.opacity(0.13)
        }
        return scheme == .dark ? Color(red: 0.155, green: 0.155, blue: 0.175) : Color.white
    }

    static func keycapBorder(_ scheme: ColorScheme, active: Bool) -> Color {
        if active {
            return scheme == .dark ? Color.accentColor.opacity(0.52) : Color.accentColor.opacity(0.36)
        }
        return scheme == .dark ? Color.white.opacity(0.11) : Color.black.opacity(0.11)
    }
}

/// Sculpted keycap badge for snippet triggers — the signature visual token of SwiftSnips.
struct KeycapBadge: View {
    let text: String
    var highlighted: Bool = false
    var dimmed: Bool = false
    var size: CGFloat = 12
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let label = text.isEmpty ? "untitled" : text
        Text(label)
            .font(.system(size: size, weight: .semibold, design: .monospaced))
            .foregroundStyle(
                text.isEmpty ? AnyShapeStyle(.tertiary)
                    : (highlighted
                        ? AnyShapeStyle(colorScheme == .dark ? Color.white : Color.accentColor)
                        : (dimmed ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary)))
            )
            .lineLimit(1)
            .padding(.horizontal, 7.5)
            .padding(.vertical, 3.5)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Surface.keycapFill(colorScheme, active: highlighted))
                    .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.35 : 0.08), radius: 0.5, x: 0, y: 1)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(Surface.keycapBorder(colorScheme, active: highlighted), lineWidth: 1)
            )
    }
}

/// Tactile press scale without view-local `@State`.
struct TactileButtonStyle: ButtonStyle {
    var pressScale: CGFloat = 0.97
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(!reduceMotion && configuration.isPressed ? pressScale : 1)
            .opacity(configuration.isPressed ? 0.88 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.11), value: configuration.isPressed)
    }
}

/// Native window drag region placed behind the empty space in our custom unified top chrome.
struct WindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> DragView { DragView() }
    func updateNSView(_ nsView: DragView, context: Context) {}

    final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
        override func mouseDown(with event: NSEvent) {
            window?.performDrag(with: event)
        }
    }
}

/// Borderless native AppKit text field with programmatic focus and keyboard navigation hooks.
struct FocusableTextField: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    var font: NSFont = .systemFont(ofSize: 13)
    var focusToken: Int? = nil
    var selectAllOnFocus: Bool = false
    var onEscape: (() -> Void)? = nil
    var onMoveUp: (() -> Void)? = nil
    var onMoveDown: (() -> Void)? = nil
    var onSubmit: (() -> Void)? = nil

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.isBezeled = false
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.lineBreakMode = .byTruncatingTail
        field.font = font
        field.placeholderString = placeholder
        field.stringValue = text
        field.delegate = context.coordinator
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        if field.stringValue != text {
            field.stringValue = text
        }
        if field.placeholderString != placeholder {
            field.placeholderString = placeholder
        }
        if field.font != font {
            field.font = font
        }
        if let token = focusToken, token != context.coordinator.lastFocusToken {
            context.coordinator.lastFocusToken = token
            DispatchQueue.main.async {
                guard let window = field.window else { return }
                window.makeFirstResponder(field)
                if selectAllOnFocus {
                    field.currentEditor()?.selectAll(nil)
                }
            }
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: FocusableTextField
        var lastFocusToken: Int?

        init(parent: FocusableTextField) { self.parent = parent }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            if parent.text != field.stringValue {
                parent.text = field.stringValue
            }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            switch commandSelector {
            case #selector(NSResponder.cancelOperation(_:)):
                if let onEscape = parent.onEscape {
                    onEscape()
                    return true
                }
                return false
            case #selector(NSResponder.moveUp(_:)):
                if let onMoveUp = parent.onMoveUp {
                    onMoveUp()
                    return true
                }
                return false
            case #selector(NSResponder.moveDown(_:)):
                if let onMoveDown = parent.onMoveDown {
                    onMoveDown()
                    return true
                }
                return false
            case #selector(NSResponder.insertNewline(_:)):
                if let onSubmit = parent.onSubmit {
                    onSubmit()
                    return true
                }
                return false
            default:
                return false
            }
        }
    }
}

/// Curated strftime presets with live rendered examples for 1-click date insertion.
struct DateFormatPreset: Identifiable {
    let id: String
    let label: String
    let format: String

    static let all: [DateFormatPreset] = [
        .init(id: "iso", label: "ISO Date", format: "%Y-%m-%d"),
        .init(id: "slash", label: "Day / Month / Year", format: "%d/%m/%Y"),
        .init(id: "us", label: "Month / Day / Year", format: "%m/%d/%Y"),
        .init(id: "long", label: "Long Date", format: "%B %d, %Y"),
        .init(id: "short", label: "Short Date", format: "%b %d, %Y"),
        .init(id: "time24", label: "Time (24h)", format: "%H:%M"),
        .init(id: "time12", label: "Time (12h)", format: "%I:%M %p"),
        .init(id: "datetime", label: "Date & Time", format: "%Y-%m-%d %H:%M"),
        .init(id: "weekday", label: "Weekday", format: "%A")
    ]
}
