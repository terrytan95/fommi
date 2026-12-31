import SwiftUI
import UIKit

struct MobileKeyboardInput: View {
    let model: Workspace
    @State private var editor = KeyboardEditor()

    var body: some View {
        let draft = editor.draft
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                KeyboardField(model: model, editor: editor)
                    .frame(minHeight: 44)
                    .privacySensitive()
                Button(L("Send")) { editor.field?.submit() }
                    .buttonStyle(.borderedProminent)
                    .disabled(draft.commit == nil)
                    .accessibilityIdentifier("keyboard.send")
            }
            if !draft.isEmpty && !draft.composing && draft.commit == nil {
                Text(L("Send up to 512 UTF-8 bytes at a time, without line breaks."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                ForEach([(41, "Esc", L("Escape key")), (43, "⇥", L("Tab key")),
                         (42, "⌫", L("Backspace")), (40, "↩", L("Return key"))], id: \.0) { key in
                    Button {
                        guard let field = editor.field else { return }
                        if key.0 == 42 && !field.draft.isEmpty {
                            if !field.isFirstResponder { field.becomeFirstResponder() }
                            field.deleteBackward()
                        } else {
                            field.send(RemoteInput.chord(key.0))
                        }
                    } label: {
                        Text(key.1).frame(maxWidth: .infinity, minHeight: 30)
                    }
                    .disabled(draft.composing && key.0 != 42)
                    .accessibilityLabel(key.2)
                }
            }
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    let windows = model.library.computer(model.session.target)?.kind == .pc
                    let primary = windows ? 224 : 227
                    shortcut("C", 6, primary, L("Copy"))
                    shortcut("V", 25, primary, L("Paste"))
                    shortcut("A", 4, primary, L("Select all"))
                    shortcut("Z", 29, primary, L("Undo"))
                    shortcut("X", 27, primary, L("Cut"))
                    shortcut("C", 6, windows ? 227 : 224)
                    shortcut("V", 25, windows ? 227 : 224)
                }
            }
            .disabled(draft.composing)
        }
        .buttonStyle(.bordered)
        .onChange(of: model.session.editingText) { _, active in
            if !active && model.automaticKeyboard && editor.field?.draft.isEmpty == true {
                model.panel = nil
            }
        }
    }

    private func shortcut(_ letter: String, _ code: Int, _ modifier: Int, _ action: String? = nil) -> some View {
        let title = (modifier == 227 ? "⌘ " : "Ctrl ") + letter
        return Button {
            editor.field?.send(RemoteInput.chord(code, modifiers: [modifier]))
        } label: {
            Text(title).frame(minHeight: 30)
        }
        .accessibilityLabel(action.map { $0 + ", " + title } ?? title)
    }
}

@MainActor @Observable
private final class KeyboardEditor {
    @ObservationIgnored weak var field: DraftField?
    var draft = KeyboardDraft()
}

private struct KeyboardField: UIViewRepresentable {
    let model: Workspace
    let editor: KeyboardEditor

    func makeUIView(context: Context) -> DraftField {
        let field = DraftField()
        field.model = model
        field.delegate = field
        field.borderStyle = .roundedRect
        field.font = .preferredFont(forTextStyle: .body)
        field.adjustsFontForContentSizeCategory = true
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.autocapitalizationType = .none
        field.autocorrectionType = .no
        field.smartQuotesType = .no
        field.smartDashesType = .no
        field.returnKeyType = .send
        field.enablesReturnKeyAutomatically = true
        field.accessibilityIdentifier = "keyboard.draft"
        field.editor = editor
        field.addTarget(field, action: #selector(DraftField.edited), for: .editingChanged)
        editor.field = field
        return field
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: DraftField, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite else { return nil }
        let fitted = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        return CGSize(width: width, height: max(44, fitted.height))
    }

    func updateUIView(_ field: DraftField, context: Context) {
        field.placeholder = L("Type here, then send")
    }
}

// UIKit owns the selection and marked text. Read both at the instant of each action.
private final class DraftField: UITextField, UITextFieldDelegate {
    weak var model: Workspace?
    weak var editor: KeyboardEditor?
    var draft: KeyboardDraft { KeyboardDraft(text: text ?? "", composing: markedTextRange != nil) }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { becomeFirstResponder() }
    }

    @objc func edited() { editor?.draft = draft }

    // Changing the marked range need not change the string.
    override func setMarkedText(_ markedText: String?, selectedRange: NSRange) {
        super.setMarkedText(markedText, selectedRange: selectedRange)
        edited()
    }

    override func deleteBackward() {
        super.deleteBackward()
        edited()
    }

    override func unmarkText() {
        super.unmarkText()
        edited()
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        submit()
        return false
    }

    func submit() {
        guard let input = draft.commit, send([input]) else { return }
        text = ""
        edited()
    }

    @discardableResult
    func send(_ inputs: [RemoteInput]) -> Bool {
        guard markedTextRange == nil, window?.windowScene?.activationState == .foregroundActive,
              let model, model.panel == .keyboard else { return false }
        return model.sendControlKeys(inputs)
    }
}
