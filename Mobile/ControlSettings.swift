import SwiftUI

struct ControlSettings: View {
    @Environment(\.fommiTheme) private var theme
    @Bindable var model: Workspace
    @Environment(\.colorScheme) private var scheme
    @State private var query = ""
    @State private var bluetoothHelp = false
    @State private var displayHelp = false

    private var controls: ControlPreferences { model.controls }
    private var accent: Color { theme.accent(scheme) }

    var body: some View {
        NavigationStack {
            List {
                if model.controlsError {
                    Text(L("Saved controls couldn’t be read. They are preserved."))
                }
                if matches(L("Windows"), L("Fill windows"), L("External display")) { windows }
                if matches(L("Touch"), L("Direct"), L("Trackpad"), L("Set up a Bluetooth mouse")) { touch }
                if matches(L("Touch and hold"), L("Secondary click"), L("Drag")) { hold }
                if matches(L("Trackpad"), L("Tracking speed"), L("Scrolling speed"), L("Natural scrolling")) { trackpad }
                if matches(L("Pinch to zoom"), Illustration.app.title, Illustration.picture.title) { pinch }
                if matches(L("Keyboard"), L("Show for text fields"), L("Physical keyboard"), L("Escape key")) { keyboard }
                if matches(L("Voice and typing"), L("Voice button"), L("Skydive input"), L("Dictate here"),
                           L("Dictate on Mac"), L("Mac dictation shortcut"), L("Skydive shortcut"),
                           L("Developer actions"), L("Terminal shortcuts")) { voice }
            }
            .disabled(model.controlsError)
            .disclosureGroupStyle(FullRowDisclosure())
            .scrollContentBackground(.hidden).background(Mist())
            .navigationTitle(L("Controls")).navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: L("Search controls"))
            .searchPresentationToolbarBehavior(.avoidHidingContent)
            .toolbar {
                if model.demo {
                    ToolbarItem(placement: .topBarLeading) { DemoTag() }
                        .sharedBackgroundVisibility(.hidden)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("Done")) { model.panel = nil }.accessibilityIdentifier("controls.done")
                }
            }
        }
        .tint(accent)
        .onAppear { model.session.blur() }
    }

    private func matches(_ terms: String...) -> Bool {
        let filter = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return filter.isEmpty || terms.contains { $0.localizedCaseInsensitiveContains(filter) }
    }

    private var windows: some View {
        Section {
            Toggle(L("Fill windows"), isOn: $model.controls.fillWindows)
                .accessibilityIdentifier("controls.fill")
            DisclosureGroup(isExpanded: $displayHelp) {
                Toggle(L("Use as keyboard and trackpad"), isOn: $model.controls.externalDisplay)
                    .accessibilityIdentifier("controls.external")
                Text(L("Show the session picture on a connected display. This device stays in control. Without a separate display scene, the picture stays here."))
                    .font(.footnote).foregroundStyle(.secondary)
            } label: {
                Label(L("External display"), systemImage: "display")
            }
        } header: { Text(L("Windows")) }
        footer: {
            Text(L("With control on a supported Mac, fit each standard window to the shared display once. Later manual resizing is preserved. Turning this off won’t restore earlier sizes."))
        }
    }

    private var touch: some View {
        Section {
            HStack {
                choice(.direct, selected: controls.touch == .direct) { model.controls.touch = .direct }
                choice(.trackpad, selected: controls.touch == .trackpad) { model.controls.touch = .trackpad }
            }
            Toggle(L("Direct touch with a mouse or trackpad"), isOn: $model.controls.directWithPointer)
                .accessibilityIdentifier("controls.directWithPointer")
            DisclosureGroup(isExpanded: $bluetoothHelp) {
                Text(L("Put the mouse in pairing mode. In Settings → Bluetooth, select it and review any pairing prompt. Return to Fommi to use it."))
                    .font(.callout).foregroundStyle(.secondary)
            } label: {
                Label(L("Set up a Bluetooth mouse"), systemImage: "computermouse")
            }
        } header: { Text(L("Touch")) }
        footer: {
            Text(controls.touch == .direct
                 ? L("Tap where you want to click. Slide one finger to drag.")
                 : L("Slide to move the pointer. Tap to click at the pointer. Use two fingers to scroll."))
        }
    }

    private var hold: some View {
        Section {
            HStack {
                choice(.secondary, selected: controls.holdForSecondary) { model.controls.holdForSecondary = true }
                choice(.drag, selected: !controls.holdForSecondary) { model.controls.holdForSecondary = false }
            }
            Toggle(L("Hold for secondary click"), isOn: $model.controls.holdForSecondary)
                .accessibilityIdentifier("controls.hold")
        } header: { Text(L("Touch and hold")) }
        footer: {
            Text(L("Two fingers always tap for a secondary click. While dragging, put another finger down before lifting the first to continue. Lift all fingers to drop."))
        }
    }

    private var trackpad: some View {
        Section(L("Trackpad")) {
            speed(L("Tracking speed"), value: $model.controls.trackingSpeed, id: "controls.tracking")
            speed(L("Scrolling speed"), value: $model.controls.scrollingSpeed, id: "controls.scrolling")
            Toggle(L("Natural scrolling"), isOn: $model.controls.naturalScrolling)
                .accessibilityIdentifier("controls.natural")
        }
    }

    private func speed(_ title: String, value: Binding<Double>, id: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title)
                Spacer()
                Text(value.wrappedValue.formatted(.number.precision(.fractionLength(0...2))) + "×")
                    .foregroundStyle(.secondary).monospacedDigit()
            }
            Slider(value: value, in: ControlPreferences.speedRange, step: 0.05) { Text(title) }
                minimumValueLabel: { Image(systemName: "tortoise.fill") }
                maximumValueLabel: { Image(systemName: "hare.fill") }
                .accessibilityIdentifier(id)
        }.padding(.vertical, 5)
    }

    private var pinch: some View {
        Section {
            HStack {
                choice(.app, selected: controls.pinch == .application) { model.controls.pinch = .application }
                choice(.picture, selected: controls.pinch == .picture) { model.controls.pinch = .picture }
            }
        } header: { Text(L("Pinch to zoom")) }
        footer: {
            Text(controls.pinch == .picture
                 ? L("Pinch to zoom the picture. Swipe up or down with two fingers to scroll the remote page. Drag sideways to pan a zoomed picture. A physical trackpad still zooms the remote app.")
                 : L("Pinch to zoom within the remote app. The app must support keyboard shortcuts for zooming."))
        }
    }

    @ViewBuilder private var keyboard: some View {
        Section {
            Toggle(L("Show for text fields"), isOn: $model.controls.keyboardForText)
                .accessibilityIdentifier("controls.autoKeyboard")
        } header: { Text(L("Keyboard")) }
        footer: {
            Text(L("Open the keyboard when a supported Mac reports a text field in focus. Fommi checks the field type only. Secure fields are excluded."))
        }
        Section {
            Toggle(L("Escape key"), isOn: $model.controls.showEscape)
                .accessibilityIdentifier("controls.escape")
        } header: { Text(L("Physical keyboard")) }
        footer: { Text(L("Show Esc while a hardware keyboard is connected. The on-screen keyboard always includes Esc.")) }
    }

    private var voice: some View {
        Section {
            Picker(L("Skydive input"), selection: $model.controls.skydiveInput) {
                Text(L("Skydive on Mac")).tag(ControlPreferences.Skydive.mac)
                Text(L("Compose here")).tag(ControlPreferences.Skydive.here)
            }.accessibilityIdentifier("controls.skydive")
            Picker(L("Voice button"), selection: $model.controls.voice) {
                ForEach(ControlPreferences.Voice.allCases, id: \.self) { Text($0.title).tag($0) }
            }.accessibilityIdentifier("controls.voice")
            shortcut(L("Mac dictation shortcut"), $model.controls.dictationShortcut)
            shortcut(L("Skydive shortcut"), $model.controls.skydiveShortcut)
        } header: { Text(L("Voice and typing")) }
        footer: {
            Text(L("Match each shortcut to the one on your Mac. Fommi can send the shortcut but can’t verify which app handled it. Audio is never streamed to the Mac."))
        }
    }

    private func shortcut(_ label: String, _ value: Binding<ControlPreferences.Shortcut>) -> some View {
        Picker(label, selection: value) {
            ForEach(ControlPreferences.Shortcut.allCases, id: \.self) { Text($0.title).tag($0) }
        }
    }

    private func choice(_ item: Illustration, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                item.preview(theme)
                Text(item.title).font(.subheadline.weight(selected ? .semibold : .regular))
                    .multilineTextAlignment(.center).foregroundStyle(.primary)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.title3).foregroundStyle(selected ? accent : .secondary)
            }.padding(.vertical, 10).frame(maxWidth: .infinity)
                .background(selected ? theme.soft.opacity(0.14) : .clear, in: .rect(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(
                    selected ? accent.opacity(0.60) : .clear, lineWidth: 1.5).allowsHitTesting(false))
                .contentShape(.rect)
        }
        .buttonStyle(PressFeedback()).accessibilityLabel(item.title)
        .animateLayout(selected)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("controls." + item.rawValue)
    }
}

private enum Illustration: String {
    case direct, trackpad, secondary, drag, app, picture

    var title: String {
        switch self {
        case .direct: L("Direct")
        case .trackpad: L("Trackpad")
        case .secondary: L("Secondary click")
        case .drag: L("Drag")
        case .app: L("Remote app")
        case .picture: L("Remote screen")
        }
    }

    func preview(_ theme: ColorTheme) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12).fill(theme.ink)
            RoundedRectangle(cornerRadius: 9)
                .fill(LinearGradient(colors: [theme.soft, theme.strong, theme.ink], startPoint: .topLeading, endPoint: .bottomTrailing))
                .padding(3)
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 2) {
                    ForEach(0..<3) { _ in Circle().fill(theme.strong.opacity(0.4)).frame(width: 3, height: 3) }
                }
                RoundedRectangle(cornerRadius: 2).fill(theme.soft.opacity(0.45)).frame(height: 8)
                Capsule().fill(theme.strong.opacity(0.3)).frame(width: 20, height: 3)
            }.padding(5).frame(width: 46, height: 41)
                .background(.white, in: .rect(cornerRadius: 6))
                .scaleEffect(self == .picture ? 1.13 : 1)
                .offset(x: self == .picture ? 0 : -4, y: -15)
            if self != .direct {
                Image(systemName: symbol)
                    .font(.callout.bold()).dynamicTypeSize(...DynamicTypeSize.accessibility2).foregroundStyle(.black)
                    .shadow(color: .white, radius: 1).offset(x: 7, y: -8)
            }
            if self == .picture {
                RoundedRectangle(cornerRadius: 3).fill(theme.soft)
                    .frame(width: 26, height: 18)
                    .overlay(RoundedRectangle(cornerRadius: 2).fill(.white.opacity(0.8))
                        .frame(width: 14, height: 10).offset(x: -3))
                    .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(theme.ink, lineWidth: 1.5)
                        .frame(width: 10, height: 14).offset(x: 4))
                    .offset(x: 11, y: 26)
            } else if self != .app {
                HStack(spacing: 4) {
                    ForEach(0..<(self == .secondary ? 2 : 1), id: \.self) { _ in
                        Circle().fill(.white.opacity(0.56)).frame(width: 13, height: 13)
                            .overlay(Circle().stroke(theme.ink.opacity(0.4)))
                    }
                }.offset(x: self == .drag ? 11 : 0, y: self == .direct ? -7 : 28)
            }
            Capsule().fill(.white.opacity(0.8)).frame(width: 21, height: 2).offset(y: 46)
        }.frame(width: 66, height: 108).accessibilityHidden(true)
    }

    private var symbol: String {
        switch self {
        case .app: "plus.magnifyingglass"
        case .picture: "arrow.up.left.and.arrow.down.right"
        default: "cursorarrow"
        }
    }
}

extension ControlPreferences.Voice {
    var title: String {
        switch self {
        case .ask: L("Ask each time")
        case .here: L("Dictate here")
        case .mac: L("Dictate on Mac")
        case .skydive: "Skydive"
        case .developer: L("Developer actions")
        }
    }
}

extension ControlPreferences.Shortcut {
    var title: String {
        switch self {
        case .unset: L("Not configured")
        case .controlSpace: "⌃ " + L("Space")
        case .optionSpace: "⌥ " + L("Space")
        case .commandShiftSpace: "⇧⌘ " + L("Space")
        case .doubleControl: L("Control twice")
        case .doubleRightCommand: L("Right Command twice")
        }
    }
}
