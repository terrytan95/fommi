import Foundation

struct DeveloperPrompt {
    let events: [RemoteInput]
    let multiline: Bool

    init?(_ text: String) {
        guard text.utf8.count <= 4096, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let lines = text.split(omittingEmptySubsequences: false) { $0 == "\n" || $0 == "\r\n" || $0 == "\r" }
        // Leave room in the 96-packet queue for key releases and other session traffic.
        guard lines.count <= 16 else { return nil }
        var events: [RemoteInput] = []
        for (index, line) in lines.enumerated() {
            if index > 0 { events += RemoteInput.chord(40, modifiers: [225]) }
            var chunk = ""
            for character in line {
                guard !character.isNewline else { return nil }
                if chunk.utf8.count + character.utf8.count > 512 {
                    events.append(RemoteInput(kind: .text, text: chunk))
                    chunk = ""
                }
                chunk.append(character)
            }
            if !chunk.isEmpty { events.append(RemoteInput(kind: .text, text: chunk)) }
        }
        guard events.allSatisfy(\.valid) else { return nil }
        self.events = events
        multiline = lines.count > 1
    }
}

enum TerminalShortcut: Int, CaseIterable {
    case previous = 82, next = 81, complete = 43, escape = 41
    case start = 4, end = 8, search = 21, clear = 15, interrupt = 6

    var events: [RemoteInput] {
        switch self {
        case .previous, .next, .complete, .escape: RemoteInput.chord(rawValue)
        case .start, .end, .search, .clear, .interrupt: RemoteInput.chord(rawValue, modifiers: [224])
        }
    }
}

enum DraftEdit {
    case newline, codeBlock

    func apply(to text: inout String, selection: Range<String.Index>?) -> String.Index {
        // Dictation can replace the draft while SwiftUI still holds the previous selection.
        func boundary(_ index: String.Index) -> String.Index? {
            index == text.endIndex ? text.endIndex : text.indices.first { $0 == index }
        }
        var range = text.endIndex..<text.endIndex
        if let selection, let lower = boundary(selection.lowerBound),
           let upper = boundary(selection.upperBound), lower <= upper {
            range = lower..<upper
        }
        let after = text[range.upperBound...]
        var suffixBytes = after.utf8.count
        switch self {
        case .newline:
            text.replaceSubrange(range, with: "\n")
        case .codeBlock:
            let before = text[..<range.lowerBound]
            let opening = before.isEmpty || before.last?.isNewline == true ? "```\n" : "\n```\n"
            let closing = after.isEmpty || after.first?.isNewline == true ? "\n```" : "\n```\n"
            text.replaceSubrange(range, with: opening + text[range] + closing)
            suffixBytes += closing.utf8.count
        }
        let caret = text.utf8.index(text.endIndex, offsetBy: -suffixBytes)
        return caret.samePosition(in: text) ?? text.endIndex
    }
}
