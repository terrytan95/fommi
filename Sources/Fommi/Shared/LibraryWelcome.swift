import SwiftUI

struct LibraryNavigation: View {
    @Environment(\.fommiTheme) private var theme
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.accessibilityReduceMotion) private var noMotion
    let model: Workspace

    var body: some View {
        VStack(spacing: 5) {
            ForEach(model.sections, id: \.self) { section in
                let selected = model.section == section
                Button { model.navigate(section) } label: {
                    LibrarySectionLabel(section: section, selected: selected)
                }
                .buttonStyle(PressFeedback())
                .anchorPreference(key: SelectionBounds.self, value: .bounds) { selected ? $0 : nil }
                .accessibilityIdentifier("sidebar." + section.rawValue)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        // Move only the highlight. Each button keeps a stable accessibility frame during a switch.
        .backgroundPreferenceValue(SelectionBounds.self) { anchor in
            if let anchor {
                GeometryReader { proxy in
                    let bounds = proxy[anchor]
                    Capsule().fill(solid ? theme.soft.opacity(0.25) : .clear)
                        .glassEffect(solid ? .identity : .regular.tint(theme.soft.opacity(0.23)), in: .capsule)
                        .frame(width: bounds.width, height: bounds.height)
                        .position(x: bounds.midX, y: bounds.midY)
                        .animation(noMotion ? nil : FommiMotion.slide, value: model.section)
                }
                .accessibilityHidden(true).allowsHitTesting(false)
            }
        }
    }

    private struct SelectionBounds: PreferenceKey {
        static var defaultValue: Anchor<CGRect>? { nil }
        static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
            value = value ?? nextValue()
        }
    }
}

private struct LibrarySectionLabel: View {
    @Environment(\.fommiTheme) private var theme
    @Environment(\.colorScheme) private var scheme
    let section: SectionID
    let selected: Bool

    var body: some View {
        HStack(spacing: 12) {
            section.icon(size: 21)
                .font(.system(size: 18, weight: .medium))
                .frame(width: 24)
                .foregroundStyle(selected ? theme.accent(scheme) : .primary)
            Text(section.title)
                #if os(macOS)
                .font(.system(size: 15))
                #else
                .font(.body)
                #endif
                .fontWeight(selected ? .semibold : .regular)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
        .contentShape(.capsule)
    }
}

struct LibraryWelcome: View {
    @Environment(\.fommiTheme) private var theme
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var solid
    let model: Workspace
    let toggleDemo: () -> Void
    #if os(iOS)
    let scan: () -> Void
    #endif

    var body: some View {
        VStack(spacing: 22) {
            VStack(spacing: 10) {
                illustration
                Text(L("Add your first computer"))
                    .font(.system(.title, design: .rounded, weight: .bold))
                    .accessibilityAddTraits(.isHeader)
                #if os(macOS)
                Text(L("Use a pairing code, host name, or IP address."))
                    .foregroundStyle(.secondary)
                #else
                if !model.demo {
                    Text(L("Scan the Fommi QR code on your own Mac or PC. This saves the computer without granting control."))
                        .font(.subheadline).foregroundStyle(.secondary)
                        .accessibilityIdentifier("empty.guidance")
                }
                #endif
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)

            #if os(iOS)
            if !model.demo {
                Button(action: scan) {
                    Label(L("Scan QR code"), systemImage: "qrcode.viewfinder")
                        .frame(maxWidth: .infinity, minHeight: 32)
                        .font(.headline)
                }
                .buttonStyle(.glassProminent).controlSize(.large).tint(theme.strong)
                .accessibilityIdentifier("empty.scan")
                .disabled(model.storageError || model.session.target != nil)
            }
            VStack(spacing: 0) {
                if !model.demo {
                    option("laptopcomputer", L("Pair with a Mac"), L("Apple Account or USB cable")) {
                        model.panel = .pairingCode
                    }
                    .accessibilityIdentifier("empty.pair")
                    .disabled(model.storageError || model.session.target != nil)
                    Divider().padding(.leading, 68)
                }
                option("keyboard", L("Add manually"), L("Pairing code, host name, or IP address")) {
                    model.panel = .computer(nil)
                }
                .accessibilityIdentifier("empty.add")
            }
            .controlGlass(solid, radius: 24)
            #else
            Button { model.panel = .computer(nil) } label: {
                Label(L("Add computer"), systemImage: "plus")
                    .frame(minWidth: 190, minHeight: 27)
            }
            .buttonStyle(.glassProminent).controlSize(.large).tint(theme.strong)
            .accessibilityIdentifier("empty.add")
            if !model.demo {
                MobilePairingButton(model: model)
            }
            #endif
            if !model.demo {
                Button(action: toggleDemo) {
                    Label(L("Explore in Demo"), systemImage: "play.circle")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(theme.accent(scheme))
                        #if os(iOS)
                        .frame(minWidth: 152, minHeight: 30)
                        #else
                        .frame(minWidth: 190, minHeight: 27)
                        #endif
                }
                .buttonStyle(.glass)
                #if os(iOS)
                .controlSize(.large)
                #endif
                    .accessibilityIdentifier("empty.demo")
                    .disabled(!model.canToggleDemo)
            }
        }
        .frame(maxWidth: 388)
        .frame(maxWidth: .infinity)
    }

    private var illustration: some View {
        ZStack {
            if !solid {
                Circle().fill(RadialGradient(colors: [theme.soft.opacity(0.24), .clear],
                                             center: .center, startRadius: 12, endRadius: 118))
                    .frame(width: 236, height: 236)
            }
            DeviceArt(kind: .desktop, width: 150)
            Mascot(size: 38).shadow(color: .black.opacity(0.14), radius: 5, y: 3).offset(y: -11)
            #if os(iOS)
            RoundedRectangle(cornerRadius: 9)
                .fill(LinearGradient(colors: [theme.strong, theme.soft, .white],
                                     startPoint: .bottomLeading, endPoint: .topTrailing))
                .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(.black.opacity(0.84), lineWidth: 3) }
                .overlay(alignment: .top) { Capsule().frame(width: 12, height: 3).foregroundStyle(.black).padding(.top, 5) }
                .frame(width: 34, height: 68)
                .shadow(color: .black.opacity(0.2), radius: 5, y: 4)
                .offset(x: 60, y: 16)
            #endif
        }
        .frame(height: 118)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    #if os(iOS)
    private func option(_ symbol: String, _ title: String, _ detail: String,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 13) {
                Image(systemName: symbol).font(.title3)
                    .foregroundStyle(theme.accent(scheme))
                    .frame(width: 38, height: 38)
                    .background(theme.soft.opacity(0.16), in: .rect(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.headline)
                    Text(detail).font(.subheadline).foregroundStyle(.primary.opacity(0.76))
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 17).padding(.vertical, 15).contentShape(.rect)
        }.buttonStyle(PressFeedback())
    }
    #endif
}
