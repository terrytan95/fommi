import SwiftUI

// Only the header toggles the section. Its expanded controls remain independent.
struct FullRowDisclosure: DisclosureGroupStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { configuration.isExpanded.toggle() } label: {
                HStack(spacing: 9) {
                    configuration.label
                    Spacer(minLength: 6)
                    Image(systemName: "chevron.right")
                        .rotationEffect(.degrees(configuration.isExpanded ? 90 : 0))
                        .font(.caption.bold()).foregroundStyle(.secondary).accessibilityHidden(true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .settingsRow().contentShape(.rect)
            }
            .buttonStyle(PressFeedback())
            .accessibilityValue(configuration.isExpanded ? L("Expanded") : L("Collapsed"))
            if configuration.isExpanded { configuration.content }
        }.animateLayout(configuration.isExpanded)
    }
}

struct SettingsCard<Content: View>: View {
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorScheme) private var scheme
    var verticalInset: CGFloat = 4
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14).padding(.vertical, verticalInset)
            .background {
                let fill = scheme == .light ? Color.white : Color(white: 0.16)
                RoundedRectangle(cornerRadius: 17).fill(fill.opacity(solid ? 1 : 0.78))
                    .shadow(color: .black.opacity(0.035), radius: 5, y: 2)
            }
            .overlay(RoundedRectangle(cornerRadius: 17).strokeBorder(.primary.opacity(0.08)))
    }
}

struct IdentityNotice: View {
    let model: Workspace

    var body: some View {
        if !model.demo && model.identityExpiring {
            Label(L("This device’s identity expires soon or has expired. You’ll need to pair again after renewal."), systemImage: "exclamationmark.triangle")
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("settings.identity.expiry")
        }
    }
}

struct SettingsHeading: View {
    let title: String
    var body: some View {
        Text(title).font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary).padding(.leading, 3)
            .accessibilityAddTraits(.isHeader)
    }
}

struct SettingSymbol: View {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.fommiTheme) private var theme
    @Environment(\.colorScheme) private var scheme
    let name: String
    var body: some View {
        Image(systemName: name).font(.body.weight(.medium))
            .foregroundStyle(enabled ? theme.accent(scheme) : Color.secondary).frame(width: 19)
            .accessibilityHidden(true)
    }
}

extension View {
    func settingsRow() -> some View {
        #if os(macOS)
        frame(maxWidth: .infinity, minHeight: 48, alignment: .leading).contentShape(.rect)
        #else
        frame(minHeight: 44).contentShape(.rect)
        #endif
    }
}

struct SettingLabel: View {
    let title: String
    let icon: String

    var body: some View {
        #if os(macOS)
        HStack(spacing: 9) {
            SettingSymbol(name: icon)
            Text(title).multilineTextAlignment(.leading)
        }
        #else
        Label { Text(title).multilineTextAlignment(.leading) } icon: {
            Image(systemName: icon).foregroundStyle(.tint)
        }
        #endif
    }
}

struct SettingLine<Control: View>: View {
    let title: String
    let icon: String
    let id: String
    @ViewBuilder let control: Control

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                label.fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 0)
                control.fixedSize(horizontal: true, vertical: false)
            }
            VStack(alignment: .leading, spacing: 5) {
                label
                control
            }.padding(.vertical, 6)
        }
        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
    }

    private var label: some View {
        HStack(spacing: 9) {
            SettingSymbol(name: icon)
            Text(title).accessibilityIdentifier(id + ".label")
        }
    }
}

struct TransportSetting: View {
    @Binding var mode: TransportMode
    static var explanation: String {
        L("Applies to new connections. Control and keyframes always use TCP.")
    }

    var body: some View {
        #if os(macOS)
        SettingLine(title: L("Transport mode"), icon: "arrow.left.arrow.right", id: "settings.transport") {
            picker.labelsHidden().controlSize(.large)
        }
        #else
        picker
        #endif
    }

    private var picker: some View {
        Picker(selection: $mode) {
            ForEach(TransportMode.allCases, id: \.self) { Text($0.title).tag($0) }
        } label: {
            SettingLabel(title: L("Transport mode"), icon: "arrow.left.arrow.right")
        }
        .pickerStyle(.menu).accessibilityIdentifier("settings.transport")
    }
}

struct PicturePresetMenu: View {
    @Bindable var model: Workspace
    @Environment(\.fommiTheme) private var theme
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceTransparency) private var solid

    private var hint: String {
        switch model.streamQuality {
        case .responsive: L("Prioritize quick input and motion.")
        case .balanced: L("Adapt to motion and network speed.")
        case .detail: L("Keep text and fine edges sharp.")
        case .economy: L("Reduce data use on slower networks.")
        }
    }

    var body: some View {
        Menu {
            Picker(L("Stream quality"), selection: $model.streamQuality) {
                ForEach(StreamQuality.allCases, id: \.self) { Text($0.title).tag($0) }
            }
        } label: {
            HStack(spacing: 12) {
                if !typeSize.isAccessibilitySize { artwork }
                VStack(alignment: .leading, spacing: 3) {
                    Text(L("Stream quality")).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                    Text(model.streamQuality.title)
                        .font(.system(.title3, design: .rounded, weight: .bold))
                    Text(hint).font(.caption).foregroundStyle(.secondary)
                }.multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down").font(.caption.bold())
                    .foregroundStyle(theme.accent(scheme)).accessibilityHidden(true)
            }
            .padding(14).contentShape(.rect)
            .background {
                if solid {
                    RoundedRectangle(cornerRadius: 18).fill(theme.surface(scheme))
                        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(theme.soft.opacity(0.45)))
                }
            }
            .glassEffect(solid ? .identity : .regular.tint(theme.soft.opacity(0.18)).interactive(),
                         in: .rect(cornerRadius: 18))
        }
        .menuIndicator(.hidden).buttonStyle(.plain)
        .accessibilityLabel(L("Stream quality")).accessibilityValue(model.streamQuality.title)
        .accessibilityHint(hint).accessibilityIdentifier("session.quality")
    }

    // Match the landscape swatches in the color theme gallery.
    private var bezel: Color { scheme == .dark ? theme.soft : theme.ink }

    private var artwork: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .topLeading) {
                LinearGradient(colors: [theme.soft, theme.glow.opacity(0.7)], startPoint: .top, endPoint: .bottom)
                Circle().fill(.white.opacity(0.9)).frame(width: 9, height: 9).offset(x: 9, y: 6)
                Ellipse().fill(theme.strong.opacity(0.55)).frame(width: 68, height: 28).offset(x: 14, y: 14)
                Ellipse().fill(theme.strong).frame(width: 76, height: 30).offset(x: -22, y: 21)
            }
            .frame(width: 56, height: 36, alignment: .topLeading)
            .clipShape(.rect(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(bezel.opacity(0.75), lineWidth: 2))
            Rectangle().fill(bezel).frame(width: 5, height: 5)
            Capsule().fill(bezel).frame(width: 22, height: 2)
        }.accessibilityHidden(true)
    }
}

struct SettingsLink: View {
    @Environment(\.isEnabled) private var enabled
    let title: String
    let icon: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                SettingLabel(title: title, icon: icon)
                Spacer()
                if enabled {
                    Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
            }
            .settingsRow()
            .foregroundStyle(enabled ? Color.primary : Color.secondary)
        }.buttonStyle(PressFeedback()).accessibilityLabel(title)
    }
}
