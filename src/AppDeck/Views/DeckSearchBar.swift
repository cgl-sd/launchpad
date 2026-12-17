import AppKit
import SwiftUI

struct DeckSearchBar: View {
    @Bindable var store: DeckStore
    @Binding var active: Bool
    @State private var hoveringTextArea = false
    @State private var previousDarkInk: Bool?
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let editing = active || !store.query.isEmpty
        let brightness = store.backdropBrightness(at: store.searchBarFrame, includeFolderShade: false).mean
        // Keep one foreground across the capsule, even over a moving gradient.
        let threshold = previousDarkInk.map { $0 ? 0.43 : 0.49 } ?? 0.46
        let darkInk = brightness > threshold
        let ink = darkInk ? NSColor(white: 0.07, alpha: 1) : NSColor.white
        let hint = ink.withAlphaComponent(contrast == .increased ? 0.96 : 0.82)

        HStack(spacing: 9) {
            Button { active = true } label: {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 15, weight: .medium))
                    .frame(width: 18, height: 28)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Search apps")

            if editing {
                DeckTextField(
                    text: $store.query,
                    isFocused: $active,
                    onSubmit: { store.activateSelection() },
                    ink: ink,
                    placeholder: NSAttributedString(
                        string: String(localized: "Search apps"),
                        attributes: [.foregroundColor: hint, .font: NSFont.systemFont(ofSize: 15)]
                    )
                )
                .frame(maxWidth: .infinity, maxHeight: 24)
                .accessibilityLabel("Search apps")
                .accessibilityIdentifier("deckSearchField")
            } else {
                Text("Search apps")
                    .font(.system(size: 15))
                    .foregroundStyle(Color(nsColor: hint))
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
        .foregroundStyle(Color(nsColor: ink))
        .padding(.horizontal, 13)
        .frame(width: 241, height: 40)
        .background {
            DeckGlassSurface(radius: 20)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .overlay { Capsule().strokeBorder(.white.opacity(editing ? 0.26 : 0.13)).allowsHitTesting(false) }
        .onChange(of: darkInk, initial: true) { _, value in previousDarkInk = value }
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

/// The search field and folder editor share the native field editor. Apply
/// the current field's colors when focus moves or the wallpaper changes.
struct DeckTextField: NSViewRepresentable {
    @Binding var text: String
    @Binding var isFocused: Bool
    let onSubmit: () -> Void
    var onCancel: (() -> Void)?
    var fontSize: CGFloat = 15
    var alignment: NSTextAlignment = .left
    var selectAllOnFocus = false
    var ink: NSColor = .white
    var placeholder: NSAttributedString?

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSTextField {
        let field = DeckNSTextField()
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: fontSize)
        field.alignment = alignment
        field.textColor = ink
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
        let editor = field.currentEditor() as? NSTextView
        if editor?.hasMarkedText() != true {
            let updateHint = field.placeholderAttributedString != placeholder
            let updateInk = field.textColor != ink
            if updateInk { field.textColor = ink }
            if updateHint {
                field.placeholderAttributedString = placeholder
                // AppKit copies the placeholder when the shared editor takes focus.
                if let editor { _ = field.cell?.setUpFieldEditorAttributes(editor) }
            }
            if let editor, updateHint || updateInk { context.coordinator.updateEditor(editor) }
            if field.stringValue != text { field.stringValue = text }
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
        var parent: DeckTextField

        init(_ parent: DeckTextField) {
            self.parent = parent
        }

        func focus(_ field: NSTextField) {
            guard parent.isFocused, let window = field.window, field.currentEditor() == nil else { return }
            DispatchQueue.main.async { [weak self, weak field] in
                guard let self, let field, field.window === window, self.parent.isFocused,
                      field.currentEditor() == nil else { return }
                window.makeFirstResponder(field)
                guard let editor = field.currentEditor() as? NSTextView else { return }
                self.updateEditor(editor)
                if self.parent.selectAllOnFocus {
                    editor.selectAll(nil)
                } else {
                    editor.setSelectedRange(NSRange(location: editor.string.utf16.count, length: 0))
                }
            }
        }

        func updateEditor(_ editor: NSTextView) {
            editor.insertionPointColor = parent.ink
            if !editor.hasMarkedText(), editor.textColor != parent.ink {
                editor.textColor = parent.ink
            }
        }

        func controlTextDidBeginEditing(_ obj: Notification) {
            if let field = obj.object as? NSTextField,
               let editor = field.currentEditor() as? NSTextView {
                updateEditor(editor)
            }
        }

        func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSTextField else { return }
            if parent.text != field.stringValue {
                parent.text = field.stringValue
            }
            if let editor = field.currentEditor() as? NSTextView {
                updateEditor(editor)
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

private final class DeckNSTextField: NSTextField {
    var onMoveToWindow: (() -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            onMoveToWindow?()
        }
    }
}
