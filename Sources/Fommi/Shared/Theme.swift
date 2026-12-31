import ImageIO
import SwiftUI
import Synchronization

#if SWIFT_PACKAGE
private let resources = Bundle.module
#else
private let resources = Bundle.main
#endif

enum AppLanguage: String, CaseIterable {
    case system, simplified = "zh-Hans", traditional = "zh-Hant", english = "en"

    var locale: Locale { self == .system ? .autoupdatingCurrent : Locale(identifier: rawValue) }

    var title: String {
        switch self {
        case .system: L("Follow System")
        case .simplified: "简体中文"
        case .traditional: "繁體中文"
        case .english: "English"
        }
    }

    func text(_ key: String) -> String {
        if self == .system { return resources.localizedString(forKey: key, value: nil, table: nil) }
        return resources.localizedString(forKey: key, value: nil, table: nil,
                                         localizations: [Locale.Language(identifier: rawValue)])
    }
}

// Labels are also formatted outside SwiftUI. Track reads without replacing the
// workspace, recreating a session, or changing the operating system's language.
final class Translations: Observable, Sendable {
    static let shared = Translations()
    private let stored = Mutex(AppLanguage.system)
    private let registrar = ObservationRegistrar()

    var language: AppLanguage {
        get {
            registrar.access(self, keyPath: \.language)
            return stored.withLock { $0 }
        }
        set {
            guard language != newValue else { return }
            registrar.withMutation(of: self, keyPath: \.language) {
                stored.withLock { $0 = newValue }
            }
        }
    }
}

func L(_ key: String) -> String {
    Translations.shared.language.text(key)
}

struct LanguagePicker: View {
    @Binding var selection: AppLanguage

    var body: some View {
        Picker(selection: $selection) {
            ForEach(AppLanguage.allCases, id: \.self) { choice in
                Text(verbatim: choice.title).tag(choice)
            }
        } label: {
            Label(L("Language"), systemImage: "globe")
        }
        .pickerStyle(.menu)
        .accessibilityIdentifier("settings.language")
    }
}

extension AppearanceMode {
    var scheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }

    var title: String {
        switch self {
        case .system: L("Follow System")
        case .light: L("Light")
        case .dark: L("Dark")
        }
    }
}

struct AppearancePicker: View {
    @Binding var selection: AppearanceMode

    var body: some View {
        Picker(selection: $selection) {
            ForEach(AppearanceMode.allCases, id: \.self) { mode in
                Text(mode.title).tag(mode)
            }
        } label: {
            Label(L("Appearance"), systemImage: "circle.lefthalf.filled")
        }
        #if os(macOS)
        .pickerStyle(.segmented).controlSize(.large)
        #else
        .pickerStyle(.menu)
        #endif
        .accessibilityIdentifier("settings.appearance")
    }
}

extension Color {
    static let mintLeaf = Color(red: 0.388, green: 0.722, blue: 0.643)
    static let pine = Color(red: 0.025, green: 0.39, blue: 0.31)
    static let ink = Color(red: 0.07, green: 0.17, blue: 0.155)
}

struct Mist: View {
    @Environment(\.fommiTheme) private var theme
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var solid

    var body: some View {
        let dark = scheme == .dark
        ZStack {
            theme.surface(scheme)
            if !solid {
                RadialGradient(colors: [theme.soft.opacity(theme == .mint ? (dark ? 0.15 : 0.22) : (dark ? 0.20 : 0.36)), .clear],
                               center: .topLeading, startRadius: 0, endRadius: 500)
                RadialGradient(colors: [theme.glow.opacity(theme == .mint ? (dark ? 0.055 : 0.09) : (dark ? 0.10 : 0.22)), .clear],
                               center: .bottomTrailing, startRadius: 0, endRadius: 380)
            }
        }.ignoresSafeArea()
    }
}

struct TailscaleMark: View {
    let size: CGFloat

    var body: some View {
        Image("TailscaleMark", bundle: resources)
            .resizable().renderingMode(.original)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

struct Mascot: View {
    var size: CGFloat = 36
    @Environment(\.colorScheme) private var scheme

    private static let light = artwork("Fommi-mark")
    private static let dark = artwork("Fommi-Dark-mark")

    static func artwork(_ name: String) -> Image {
        guard let url = resources.url(forResource: name, withExtension: "png"),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return Image(systemName: "location.north.fill")
        }
        return Image(decorative: image, scale: 1)
    }

    var body: some View {
        (scheme == .dark ? Self.dark : Self.light)
            .resizable().renderingMode(.original).interpolation(.high)
            .frame(width: size, height: size)
            .clipShape(.rect(cornerRadius: size * 0.225, style: .continuous))
            .accessibilityHidden(true)
    }
}

struct DemoTag: View {
    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "play.rectangle.fill").accessibilityHidden(true)
            Text(L("Demo")).accessibilityIdentifier("demo.label")
        }
            .font(.system(size: 12, weight: .bold, design: .rounded))
            .foregroundStyle(Color(red: 0.35, green: 0.16, blue: 0.025))
            .padding(.horizontal, 9).padding(.vertical, 4)
            .background(Color(red: 1, green: 0.86, blue: 0.58), in: .capsule)
            .fixedSize()
    }
}

#if os(macOS)
extension View {
    // Keep the hit area inside the menu label. Borderless menus collapse it to the glyph.
    func glassMenuIcon(_ size: CGFloat, enabled: Bool = true) -> some View {
        frame(width: size, height: size)
            .contentShape(.circle)
            .glassEffect(.regular.interactive(enabled), in: .circle)
    }
}

// Selection rows keep their own resting highlight. Add glass only while pressing.
struct RowPressStyle: ButtonStyle {
    let radius: CGFloat

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.glassEffect(configuration.isPressed ? .regular.interactive() : .identity,
                                        in: .rect(cornerRadius: radius))
    }
}

struct PrimaryButton: PrimitiveButtonStyle {
    @Environment(\.fommiTheme) private var theme
    var wide = false

    func makeBody(configuration: Configuration) -> some View {
        Button(configuration)
            .buttonStyle(.glassProminent)
            .buttonSizing(wide ? .flexible : .fitted)
            .controlSize(.large)
            .tint(theme.strong)
    }
}
#else
struct PrimaryButton: ButtonStyle {
    @Environment(\.fommiTheme) private var theme
    @Environment(\.isEnabled) var enabled
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    var wide = false
    private let minimumHeight: CGFloat = 48

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold)).foregroundStyle(.white)
            .padding(.horizontal, 19).frame(maxWidth: wide ? .infinity : nil, minHeight: minimumHeight)
            .background(LinearGradient(colors: [theme.buttonTop, theme.strong],
                                       startPoint: .top, endPoint: .bottom), in: .capsule)
            .overlay(Capsule().stroke(.white.opacity(0.33), lineWidth: 1))
            .shadow(color: theme.strong.opacity(0.13), radius: 4, y: 3)
            .contentShape(.capsule)
            .opacity(enabled ? (configuration.isPressed ? 0.75 : 1) : 0.42)
            .scaleEffect(!reduceMotion && configuration.isPressed ? 0.98 : 1)
    }
}
#endif

extension View {
    func actionStyle(circle: Bool = false) -> some View {
        #if os(macOS)
        buttonStyle(.glass).buttonBorderShape(circle ? .circle : .capsule)
        #else
        buttonStyle(.plain)
        #endif
    }

    func actionRowStyle() -> some View {
        #if os(macOS)
        buttonStyle(.glass).buttonBorderShape(.roundedRectangle(radius: 14))
            .padding(.vertical, 4)
        #else
        buttonStyle(.plain)
        #endif
    }

    @ViewBuilder func controlGlass(_ solid: Bool, radius: CGFloat = 20) -> some View {
        if solid {
            self.background(.background, in: .rect(cornerRadius: radius))
                .overlay(RoundedRectangle(cornerRadius: radius).stroke(.secondary.opacity(0.22)))
        } else {
            self.glassEffect(.regular, in: .rect(cornerRadius: radius))
        }
    }
}

#if os(iOS)
// The surface belongs to each label, including Menu labels. The spaces between
// controls stay transparent and do not intercept taps on the remote canvas.
private struct SessionTool: ViewModifier {
    @Environment(\.fommiTheme) private var theme
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var solid
    let titled: Bool
    let selected: Bool
    let destructive: Bool
    let floating: Bool

    private let side: CGFloat = 44

    private var foreground: Color {
        if selected || floating { return .white }
        if destructive { return scheme == .dark ? Color(red: 1, green: 0.57, blue: 0.57) : Color(red: 0.75, green: 0.13, blue: 0.17) }
        return theme.accent(scheme)
    }

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, titled ? 15 : 0)
            .frame(minWidth: side, minHeight: side)
            .foregroundStyle(foreground)
            .background {
                Capsule().fill(floating ? Color.black.opacity(solid ? 1 : 0.78)
                               : (scheme == .dark ? Color(white: 0.18) : .white).opacity(solid ? 1 : 0.88))
                if selected {
                    Capsule().fill(LinearGradient(colors: [theme.buttonTop, theme.strong],
                                                  startPoint: .top, endPoint: .bottom))
                } else if destructive {
                    Capsule().fill(.red.opacity(scheme == .dark ? 0.15 : 0.07))
                }
            }
            .overlay(Capsule().strokeBorder(
                floating ? .white.opacity(0.28) : (destructive ? .red.opacity(0.2) : .primary.opacity(0.1))))
            .shadow(color: .black.opacity(floating ? 0.2 : 0.065), radius: 3, y: 2)
            .contentShape(.capsule)
    }
}

extension View {
    func sessionTool(titled: Bool = false, selected: Bool = false,
                     destructive: Bool = false, floating: Bool = false) -> some View {
        modifier(SessionTool(titled: titled, selected: selected, destructive: destructive, floating: floating))
    }
}
#endif
