import SwiftUI
import UIKit

private enum AppIcon: String, CaseIterable {
    case original, bloom = "IconBloom", orbit = "IconOrbit", surf = "IconSurf"
    case solar = "IconSolar", pixel = "IconPixel", alpine = "IconAlpine"
    case jade = "IconJade", prism = "IconPrism", midnight = "IconMidnight"

    var systemName: String? { self == .original ? nil : rawValue }

    var title: String {
        switch self {
        case .original: L("Default")
        case .bloom: L("Sakura")
        case .orbit: L("Orbit")
        case .surf: L("Surf")
        case .solar: L("Honey")
        case .pixel: L("Arcade")
        case .alpine: L("Alpine")
        case .jade: L("Bamboo")
        case .prism: L("Prism")
        case .midnight: L("Eclipse")
        }
    }

    @ViewBuilder func artwork(_ size: CGFloat) -> some View {
        if self == .original {
            Mascot(size: size)
        } else {
            Image("Preview" + rawValue.dropFirst(4))
                .resizable().renderingMode(.original).interpolation(.high)
                .scaledToFit().frame(maxWidth: size, maxHeight: size)
                .clipShape(.rect(cornerRadius: size * 0.225, style: .continuous))
                .accessibilityHidden(true)
        }
    }
}

struct AppIconSetting: View {
    @Environment(\.fommiTheme) private var theme
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.horizontalSizeClass) private var widthClass
    @State private var current = UIApplication.shared.alternateIconName
    @State private var presented = false
    @State private var updating: AppIcon?
    @State private var failed = false

    private var selected: AppIcon {
        AppIcon.allCases.first { $0.systemName == current } ?? .original
    }

    var body: some View {
        Button { presented = true } label: {
            HStack(spacing: 10) {
                Label { Text(L("App icon")).foregroundStyle(.primary) } icon: { selected.artwork(28) }
                Spacer()
                Text(selected.title).foregroundStyle(.secondary)
                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
            }
            .frame(minHeight: 44).contentShape(.rect)
        }
        .buttonStyle(PressFeedback())
        .accessibilityIdentifier("settings.icon")
        .onChange(of: phase, initial: true) { _, state in
            if state == .active { current = UIApplication.shared.alternateIconName }
        }
        .sheet(isPresented: $presented) {
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        option(.original)
                        Text(L("Themes")).font(.headline).accessibilityAddTraits(.isHeader)
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12),
                                                count: typeSize.isAccessibilitySize ? 2 : 3), spacing: widthClass == .regular ? 10 : 16) {
                            ForEach(AppIcon.allCases.dropFirst(), id: \.self) { icon in
                                option(icon)
                            }
                        }
                        if !UIApplication.shared.supportsAlternateIcons {
                            Text(L("Changing the app icon isn’t available on this device."))
                                .font(.callout).foregroundStyle(.secondary)
                        }
                    }
                    .padding(20).frame(maxWidth: 530)
                }
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("icons.gallery")
                .background(Mist())
                .navigationTitle(L("App icon"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(L("Done")) { presented = false }.disabled(updating != nil)
                            .accessibilityIdentifier("icons.done")
                    }
                }
                .interactiveDismissDisabled(updating != nil)
                .alert(L("Couldn’t change the app icon"), isPresented: $failed) {
                    Button(L("Close"), role: .cancel) {}
                } message: { Text(L("Try again when Fommi is in the foreground.")) }
            }
        }
    }

    private func option(_ icon: AppIcon) -> some View {
        let active = current == icon.systemName
        return Button { apply(icon) } label: {
            Group {
                if icon == .original {
                    HStack(spacing: 14) {
                        icon.artwork(54)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(icon.title).font(.headline)
                            Text(L("Follows the Home Screen appearance"))
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        status(icon)
                    }
                    .padding(14).background(.primary.opacity(0.05), in: .rect(cornerRadius: 21))
                } else {
                    VStack(spacing: 9) {
                        icon.artwork(94)
                            .overlay(alignment: .bottomTrailing) { status(icon).offset(x: 5, y: 5) }
                        Text(icon.title).font(.subheadline.weight(.medium))
                            .multilineTextAlignment(.center)
                    }
                    .padding(.vertical, widthClass == .regular ? 4 : 10).frame(maxWidth: .infinity)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(PressFeedback())
        .disabled(updating != nil || !UIApplication.shared.supportsAlternateIcons)
        .accessibilityLabel(icon.title)
        .animateLayout(active)
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityIdentifier("icons." + icon.rawValue)
    }

    @ViewBuilder private func status(_ icon: AppIcon) -> some View {
        if updating == icon {
            ProgressView().controlSize(.small).padding(5).background(.regularMaterial, in: .circle)
        } else if current == icon.systemName {
            Image(systemName: "checkmark.circle.fill").font(.title2)
                .symbolRenderingMode(.palette).foregroundStyle(.white, theme.strong)
                .background(.white, in: .circle).accessibilityHidden(true)
        }
    }

    private func apply(_ icon: AppIcon) {
        let app = UIApplication.shared
        guard phase == .active, app.supportsAlternateIcons, updating == nil,
              app.alternateIconName != icon.systemName else { return }
        updating = icon
        Task { @MainActor in
            defer {
                current = app.alternateIconName
                updating = nil
            }
            do { try await app.setAlternateIconName(icon.systemName) }
            catch { failed = true }
        }
    }
}
