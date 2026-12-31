struct KeyboardDraft {
    var text = ""
    var composing = false

    var isEmpty: Bool { !composing && text.isEmpty }

    var commit: RemoteInput? {
        guard !composing else { return nil }
        let input = RemoteInput(kind: .text, text: text)
        return input.valid ? input : nil
    }
}

extension RemoteInput {
    static func keyEvents(_ usages: [Int], down: Bool) -> [RemoteInput] {
        // UIKit supplies an unordered set. Modifier usages are above all supported regular keys.
        usages.sorted(by: down ? (>) : (<))
            .map { RemoteInput(kind: down ? .keyDown : .keyUp, code: $0) }
            .filter(\.valid)
    }
}
