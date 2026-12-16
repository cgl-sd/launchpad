import AppKit
import SwiftUI

struct DeckSearchBar: View {
    @Bindable var store: DeckStore
    @Binding var active: Bool
    @State private var hoveringTextArea = false

    var body: some View {
        let editing = active || !store.query.isEmpty
        HStack(spacing: 9) {
            Button { active = true } label: {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 15, weight: .medium))
                    .frame(width: 18, height: 28)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Search apps")

            if editing {
                WhiteCursorTextField(
                    placeholder: String(localized: "Search apps"),
                    text: $store.query,
                    isFocused: $active,
                    onSubmit: { store.activateSelection() }
                )
                .frame(maxWidth: .infinity, maxHeight: 24)
                .accessibilityIdentifier("deckSearchField")
            } else {
                Text("Search apps")
                    .font(.system(size: 15))
                    .foregroundStyle(.white.opacity(0.45))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture { active = true }
                    .onHover { inside in
                        if inside && !hoveringTextArea {
                            hoveringTextArea = true
                            NSCursor.iBeam.push()
                        } else if !inside && hoveringTextArea {
                            hoveringTextArea = false
                            NSCursor.pop()
                        }
                    }
                    .onDisappear {
                        if hoveringTextArea {
                            hoveringTextArea = false
                            NSCursor.pop()
                        }
                    }
                    .accessibilityLabel("Search apps")
            }

            Button {
                DeckMoreMenuController.shared.show(store: store)
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 17, weight: .medium))
                    .frame(width: 26, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("More")
        }
        .padding(.horizontal, 13)
        .frame(width: 241, height: 40)
        .background {
            DeckGlassSurface(radius: 20)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .overlay { Capsule().strokeBorder(.white.opacity(editing ? 0.26 : 0.13)).allowsHitTesting(false) }
        .background {
            GeometryReader { geometry in
                let frame = geometry.frame(in: .named("deckRoot"))
                Color.clear
                    .onAppear { store.searchBarFrame = frame }
                    .onChange(of: frame) { _, updated in store.searchBarFrame = updated }
            }
        }
        .frame(maxWidth: .infinity)
    }
}

/// Native `NSTextField` wrapper that enforces a white insertion cursor and clean
/// focus/blur handoff without SwiftUI's automatic first-responder stealing.
struct WhiteCursorTextField: NSViewRepresentable {
    let placeholder: String
    @Binding var text: String
    @Binding var isFocused: Bool
    let onSubmit: () -> Void
    var onCancel: (() -> Void)?
    var fontSize: CGFloat = 15
    var alignment: NSTextAlignment = .left
    var selectAllOnFocus = false

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSTextField {
        let field = WhiteCursorNSTextField()
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: fontSize)
        field.alignment = alignment
        field.textColor = .white
        field.placeholderAttributedString = NSAttributedString(
            string: placeholder,
            attributes: [
                .foregroundColor: NSColor.white.withAlphaComponent(0.45),
                .font: NSFont.systemFont(ofSize: fontSize)
            ]
        )
        field.lineBreakMode = .byTruncatingTail
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.delegate = context.coordinator
        field.stringValue = text
        field.onMoveToWindow = { [weak field, weak coordinator = context.coordinator] in
            if let field { coordinator?.focus(field) }
        }
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        if field.stringValue != text {
            field.stringValue = text
        }
        guard let window = field.window else { return }
        if isFocused {
            context.coordinator.focus(field)
        } else if field.currentEditor() != nil {
            DispatchQueue.main.async {
                if !context.coordinator.parent.isFocused, field.currentEditor() != nil {
                    window.makeFirstResponder(nil)
                }
            }
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: WhiteCursorTextField

        init(_ parent: WhiteCursorTextField) {
            self.parent = parent
        }

        func focus(_ field: NSTextField) {
            guard parent.isFocused, let window = field.window, field.currentEditor() == nil else { return }
            DispatchQueue.main.async { [weak self, weak field] in
                guard let self, let field, field.window === window, self.parent.isFocused,
                      field.currentEditor() == nil else { return }
                window.makeFirstResponder(field)
                guard let editor = field.currentEditor() as? NSTextView else { return }
                editor.insertionPointColor = .white
                if self.parent.selectAllOnFocus {
                    editor.selectAll(nil)
                } else {
                    editor.setSelectedRange(NSRange(location: editor.string.utf16.count, length: 0))
                }
            }
        }

        func controlTextDidBeginEditing(_ obj: Notification) {
            if let field = obj.object as? NSTextField,
               let editor = field.currentEditor() as? NSTextView {
                editor.insertionPointColor = .white
            }
        }

        func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSTextField else { return }
            if parent.text != field.stringValue {
                parent.text = field.stringValue
            }
            if let editor = field.currentEditor() as? NSTextView {
                editor.insertionPointColor = .white
            }
        }

        func controlTextDidEndEditing(_ obj: Notification) {
            if parent.isFocused {
                parent.isFocused = false
            }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.cancelOperation(_:)), let cancel = parent.onCancel {
                cancel()
                return true
            }
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                parent.onSubmit()
                return true
            }
            return false
        }
    }
}

private final class WhiteCursorNSTextField: NSTextField {
    var onMoveToWindow: (() -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            onMoveToWindow?()
        }
    }
}
