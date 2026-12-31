@preconcurrency import AVFAudio
@preconcurrency import Speech
import SwiftUI

struct VoicePanel: View {
    let model: Workspace
    @State private var choice: ControlPreferences.Voice?
    @State private var speech = LocalDictation()
    @State private var sentShortcut = false
    @State private var selection: TextSelection?
    @State private var confirmMultiline = false
    @FocusState private var editing: Bool
    @State private var startTask: Task<Void, Never>?
    @Environment(\.scenePhase) private var phase

    private var selected: ControlPreferences.Voice { choice ?? model.controls.voice }
    private var usable: Bool {
        model.canvas && model.session.canControl && model.session.phase == .connected && !model.demo
    }

    var body: some View {
        NavigationStack {
            Form {
                if usable {
                    if selected == .ask {
                        ForEach(ControlPreferences.Voice.allCases.filter { $0 != .ask }, id: \.self) { action in
                            Button(action.title) { choice = action }
                        }
                    } else {
                        if selected == .mac || selected == .skydive {
                            Section {
                                let shortcut = selected == .mac ? model.controls.dictationShortcut : model.controls.skydiveShortcut
                                if shortcut == .unset {
                                    Text(L("Choose the matching shortcut in Controls before using this action."))
                                    Button(L("Controls")) { model.panel = .controls }
                                } else {
                                    Button(L("Send shortcut") + " · " + shortcut.title) {
                                        guard model.sendControlKeys(shortcut.events) else { return }
                                        sentShortcut = true
                                        if selected == .mac || model.controls.skydiveInput == .mac { model.panel = nil }
                                    }.disabled(speech.busy)
                                    if sentShortcut { Text(L("Check the destination field on the Mac before sending text.")) }
                                }
                            } footer: {
                                Text(L("The shortcut runs on the Mac. Its microphone and permissions stay under your control."))
                            }
                        }
                        if selected == .here || selected == .developer ||
                            (selected == .skydive && model.controls.skydiveInput == .here) {
                            composer
                        }
                    }
                } else {
                    Text(L("The host allowed viewing only."))
                }
            }
            .navigationTitle(selected == .ask ? L("Voice button") : selected.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("Done")) { speech.stop(); model.panel = nil }
                }
            }
        }
        .onChange(of: selected) { _, _ in selection = nil; confirmMultiline = false }
        .onChange(of: phase) { _, value in
            if value != .active { confirmMultiline = false }
            if value == .background || value != .active && speech.listening { speech.stop() }
        }
        .onChange(of: model.session.key) { _, _ in speech.stop(); model.panel = nil }
        .onChange(of: usable) { _, enabled in if !enabled { speech.stop() } }
        .onDisappear {
            startTask?.cancel()
            speech.stop()
            speech.text = ""
        }
    }

    private var composer: some View {
        @Bindable var draft = speech
        return Section {
            if selected == .developer {
                TextField(L("Prompt or command"), text: $draft.text, selection: $selection, axis: .vertical)
                    .lineLimit(3...9).font(.body.monospaced()).textInputAutocapitalization(.never)
                    .autocorrectionDisabled().privacySensitive().disabled(speech.busy).focused($editing)
                    .accessibilityIdentifier("developer.draft")
                HStack {
                    Button { edit(.newline) } label: { Label(L("New line"), systemImage: "return") }
                    Spacer()
                    Button { edit(.codeBlock) } label: {
                        Label(L("Code block"), systemImage: "chevron.left.forwardslash.chevron.right")
                    }
                }.buttonStyle(.borderless).disabled(speech.busy)
            } else {
                TextField(L("Type here, then send"), text: $draft.text, axis: .vertical)
                    .lineLimit(2...5).autocorrectionDisabled().privacySensitive().disabled(speech.busy)
            }
            if speech.listening {
                Button(L("Stop dictation"), role: .destructive) { speech.stop() }
            } else {
                Button(L("Start dictation")) {
                    startTask?.cancel()
                    startTask = Task {
                        guard !Task.isCancelled, usable, model.panel == .voice, phase == .active else { return }
                        selection = nil
                        model.viewer?.setAudio(false)
                        await speech.start()
                    }
                }.disabled(speech.busy)
            }
            if let message = speech.issue { Text(message).foregroundStyle(.secondary) }
            if selected == .developer {
                developerActions
            } else {
                let input = RemoteInput(kind: .text, text: speech.text)
                if !input.valid && !speech.text.isEmpty {
                    Text(L("Send up to 512 UTF-8 bytes at a time, without line breaks.")).font(.footnote)
                }
                sendButtons(input.valid ? [input] : [])
            }
        } footer: {
            Text(L("Dictation runs on this device. Check the words and the destination on your computer before sending."))
        }
    }

    private func edit(_ action: DraftEdit) {
        guard !speech.busy else { return }
        var range: Range<String.Index>?
        if case .selection(let selected) = selection?.indices { range = selected }
        let caret = action.apply(to: &speech.text, selection: range)
        selection = TextSelection(insertionPoint: caret)
        editing = true
    }

    @ViewBuilder private var developerActions: some View {
        let prompt = DeveloperPrompt(speech.text)
        if let prompt, prompt.multiline {
            Button(L("Send with Shift + Return…")) { confirmMultiline = true }
                .disabled(!canSend)
                .confirmationDialog(L("Send multiple lines?"), isPresented: $confirmMultiline, titleVisibility: .visible) {
                    Button(L("Send with Shift + Return")) { send(prompt.events) }
                    Button(L("Cancel"), role: .cancel) {}
                } message: {
                    Text(L("Check the destination first. Some apps and terminals may run commands on each Shift + Return."))
                }
        } else {
            if prompt == nil && !speech.text.isEmpty {
                Text(L("Enter up to 16 lines and 4 KB of text. Use spaces instead of tabs and omit control characters.")).font(.footnote)
            }
            sendButtons(prompt?.events ?? [])
        }
        Menu {
            Section(L("Send shortcut")) {
                ForEach(TerminalShortcut.allCases, id: \.self) { shortcut in
                    Button(shortcut.title) {
                        guard canSend else { return }
                        model.sendControlKeys(shortcut.events)
                    }
                }
            }
            Button(L("Press Return on computer")) {
                guard canSend else { return }
                model.sendControlKeys(RemoteInput.chord(40))
            }
        } label: {
            Label(L("Terminal shortcuts"), systemImage: "terminal")
        }
        .disabled(!canSend)
        .accessibilityIdentifier("developer.terminal")
        .accessibilityHint(L("Select a shortcut to send it without sending the draft."))
    }

    private func sendButtons(_ events: [RemoteInput]) -> some View {
        HStack {
            Button(L("Send")) { send(events) }
            Spacer()
            Button(L("Send and press Return")) { send(events, enter: true) }
        }.buttonStyle(.borderless).disabled(!canSend || events.isEmpty)
    }

    private var canSend: Bool {
        usable && model.panel == .voice && phase == .active && !speech.busy && (selected != .skydive || sentShortcut)
    }

    private func send(_ events: [RemoteInput], enter: Bool = false) {
        guard canSend, !events.isEmpty,
              model.sendControlKeys(events + (enter ? RemoteInput.chord(40) : [])) else { return }
        selection = nil
        speech.text = ""
    }
}

private extension TerminalShortcut {
    var title: String {
        switch self {
        case .previous: L("Previous command") + " ↑"
        case .next: L("Next command") + " ↓"
        case .complete: L("Tab key")
        case .escape: L("Escape key")
        case .start: L("Start of line") + " · Ctrl+A"
        case .end: L("End of line") + " · Ctrl+E"
        case .search: L("Search history") + " · Ctrl+R"
        case .clear: L("Clear screen") + " · Ctrl+L"
        case .interrupt: L("Interrupt") + " · Ctrl+C"
        }
    }
}

@MainActor @Observable
private final class LocalDictation {
    var text = ""
    var issue: String?
    private(set) var busy = false
    private(set) var listening = false
    private let engine = AVAudioEngine()
    private var recognition: SFSpeechRecognitionTask?
    private var generation = UUID()
    private var activated = false

    func start() async {
        guard !busy else { return }
        guard let recognizer = SFSpeechRecognizer(locale: .current), recognizer.supportsOnDeviceRecognition,
              recognizer.isAvailable else {
            issue = L("On-device dictation is unavailable. Use the keyboard to enter text.")
            return
        }
        let id = UUID()
        generation = id
        busy = true
        issue = nil
        let allowed = await withCheckedContinuation { answer in
            SFSpeechRecognizer.requestAuthorization { status in answer.resume(returning: status == .authorized) }
        }
        guard generation == id, !Task.isCancelled else { return }
        let microphone = allowed ? await AVAudioApplication.requestRecordPermission() : false
        guard generation == id, !Task.isCancelled else { return }
        guard microphone, UIApplication.shared.applicationState == .active else {
            issue = microphone ? L("Return to Fommi and tap Start dictation again.")
                : L("Check microphone and speech permissions, then try again.")
            stop()
            return
        }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .measurement)
            try session.setActive(true)
            activated = true
            let node = engine.inputNode
            let format = node.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else { throw Problem.unreachable }
            let request = SFSpeechAudioBufferRecognitionRequest()
            request.requiresOnDeviceRecognition = true
            request.shouldReportPartialResults = true
            let original = text
            recognition = recognizer.recognitionTask(with: request) { @Sendable [weak self] result, error in
                let value = result?.bestTranscription.formattedString
                let ended = result?.isFinal == true || error != nil
                let failed = error != nil
                Task { @MainActor in
                    guard let self, self.generation == id else { return }
                    if let value { self.text = original + value }
                    if failed { self.issue = L("On-device dictation is unavailable. Use the keyboard to enter text.") }
                    if ended { self.stop() }
                }
            }
            node.installTap(onBus: 0, bufferSize: 1024, format: format) { @Sendable buffer, _ in
                request.append(buffer)
            }
            listening = true
            try engine.start()
        } catch {
            issue = L("On-device dictation is unavailable. Use the keyboard to enter text.")
            stop()
        }
    }

    func stop() {
        generation = UUID()
        if listening {
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
        }
        recognition?.cancel()
        recognition = nil
        if activated { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
        activated = false
        listening = false
        busy = false
    }
}
