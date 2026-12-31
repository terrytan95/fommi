import Foundation
import Testing
@testable import Fommi

@Test func developerPromptRequiresExplicitLineBreaks() throws {
    let text = "Explain this:\r\n\n    print(\"你好\")"
    let prompt = try #require(DeveloperPrompt(text))
    #expect(prompt.multiline)
    let newline = RemoteInput.chord(40, modifiers: [225])
    let expected = [RemoteInput(kind: .text, text: "Explain this:")] + newline + newline
        + [RemoteInput(kind: .text, text: "    print(\"你好\")")]
    #expect(prompt.events == expected)
    let simple = try #require(DeveloperPrompt("swift test"))
    #expect(!simple.multiline)
    #expect(simple.events == [RemoteInput(kind: .text, text: "swift test")])
}

@Test func developerPromptRejectsTheWholeDraftBeforeSending() throws {
    for invalid in ["", " \n ", "ok\n\t", "ok\n\u{1B}[31m", "a\u{2028}b", "a\u{2029}b",
                    String(repeating: "a\n", count: 16), String(repeating: "a", count: 4097)] {
        #expect(DeveloperPrompt(invalid) == nil)
    }
    let text = String(repeating: "字", count: 1364) + "🚀"
    let long = try #require(DeveloperPrompt(text))
    #expect(long.events.allSatisfy { $0.valid && $0.kind == .text })
    #expect(long.events.compactMap(\.text).joined() == text)
    let lines = try #require(DeveloperPrompt(String(repeating: "a\r", count: 15) + "b"))
    #expect(lines.events.filter { $0.kind == .keyDown && $0.code == 40 }.count == 15)
    #expect(lines.events.last?.text == "b")
}

@Test func developerDraftEditsKeepSelectionAndSurroundingText() throws {
    var draft = "解释🚀x()之后"
    let range = try #require(draft.range(of: "x()"))
    var caret = DraftEdit.codeBlock.apply(to: &draft, selection: range)
    #expect(draft == "解释🚀\n```\nx()\n```\n之后")
    #expect(draft[caret...] == "\n```\n之后")
    caret = DraftEdit.newline.apply(to: &draft, selection: caret..<caret)
    #expect(draft[..<caret] == "解释🚀\n```\nx()\n")
    draft = ""
    caret = DraftEdit.codeBlock.apply(to: &draft, selection: nil)
    draft.insert("a", at: caret)
    #expect(draft == "```\na\n```")
}

@Test func developerDraftIgnoresAnIndexInsideACombinedCharacter() {
    let old = "ab"
    let stale = old.index(after: old.startIndex)
    var draft = "e\u{0301}字"
    let caret = DraftEdit.newline.apply(to: &draft, selection: stale..<stale)
    #expect(draft == "e\u{0301}字\n")
    #expect(caret == draft.endIndex)
    draft = ""
    let end = old.endIndex
    let next = DraftEdit.codeBlock.apply(to: &draft, selection: end..<end)
    draft.insert("字", at: next)
    #expect(draft == "```\n字\n```")
}

@Test func developerShortcutsReleaseKeysAndNeverSubmitTheDraft() {
    let expected: [TerminalShortcut: [Int]] = [
        .previous: [82], .next: [81], .complete: [43], .escape: [41],
        .start: [224, 4], .end: [224, 8], .search: [224, 21], .clear: [224, 15], .interrupt: [224, 6]
    ]
    for shortcut in TerminalShortcut.allCases {
        var held = HeldInput()
        let events = shortcut.events
        #expect(events.filter { $0.kind == .keyDown }.compactMap(\.code) == expected[shortcut])
        #expect(events.allSatisfy { $0.kind == .keyDown || $0.kind == .keyUp })
        for event in events {
            let accepted = held.accept(event)
            #expect(accepted)
        }
        #expect(held.releases().isEmpty)
    }
}

@MainActor @Test func developerVoiceIsOptInAndCannotSendInDemo() throws {
    var controls = ControlPreferences()
    #expect(controls.voice == .ask)
    controls.voice = .developer
    let data = try JSONEncoder().encode(controls)
    #expect(try JSONDecoder().decode(ControlPreferences.self, from: data) == controls)
    let model = Workspace(demoAt: .now)
    model.controls = controls
    let prompt = try #require(DeveloperPrompt("Review\nthis"))
    #expect(!model.sendControlKeys(prompt.events))
    #expect(!model.sendControlKeys(TerminalShortcut.interrupt.events))
}
