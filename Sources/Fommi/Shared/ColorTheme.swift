import SwiftUI

enum ColorTheme: String, CaseIterable, Sendable {
    case mint, mistBlue, seaGlass, sage, oat, clay, rose, lilac, indigo, graphite

    var title: String {
        switch self {
        case .mint: L("Mint")
        case .mistBlue: L("Mist blue")
        case .seaGlass: L("Sea glass")
        case .sage: L("Sage")
        case .oat: L("Oat")
        case .clay: L("Clay")
        case .rose: L("Dusty rose")
        case .lilac: L("Lilac")
        case .indigo: L("Indigo")
        case .graphite: L("Graphite")
        }
    }

    private var hues: (main: Double, glow: Double) {
        switch self {
        case .mint: (163, 30)
        case .mistBlue: (205, 179)
        case .seaGlass: (175, 199)
        case .sage: (103, 66)
        case .oat: (39, 24)
        case .clay: (15, 33)
        case .rose: (342, 15)
        case .lilac: (281, 320)
        case .indigo: (237, 268)
        case .graphite: (215, 210)
        }
    }

    private var saturation: Double { self == .graphite ? 0.055 : 0.29 }

    private func tone(_ brightness: Double, strength: Double = 1) -> Color {
        Color(hue: hues.main / 360, saturation: saturation * strength, brightness: brightness)
    }

    var soft: Color { self == .mint ? .mintLeaf : tone(0.82) }
    var strong: Color { self == .mint ? .pine : tone(0.39, strength: 1.2) }
    var ink: Color { self == .mint ? .ink : tone(0.21) }
    var glow: Color {
        self == .mint ? .orange : Color(hue: hues.glow / 360, saturation: saturation * 0.75, brightness: 0.87)
    }

    func surface(_ scheme: ColorScheme) -> Color {
        if self == .mint {
            return scheme == .dark ? Color(red: 0.065, green: 0.092, blue: 0.098) :
                Color(red: 0.973, green: 0.984, blue: 0.98)
        }
        return scheme == .dark ? tone(0.12, strength: 0.65) : tone(0.985, strength: 0.09)
    }

    func accent(_ scheme: ColorScheme) -> Color { scheme == .dark ? soft : strong }
}

extension EnvironmentValues {
    @Entry var fommiTheme: ColorTheme = .mint
    @Entry var fommiFrost = false
}

// Each hosting root observes its own workspace, including the Mac status popover.
struct FommiColors: ViewModifier {
    let model: Workspace
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var solid

    func body(content: Content) -> some View {
        let theme = model.colorTheme
        content.environment(\.fommiTheme, theme)
            .environment(\.fommiFrost, model.frostedBackground && !solid)
            #if os(macOS)
            .buttonStyle(.glass)
            .tint(theme == .mint ? nil : theme.accent(scheme))
            #else
            .tint(theme.accent(scheme))
            #endif
    }
}

struct FrostSetting: View {
    @Binding var enabled: Bool

    var body: some View {
        Toggle(isOn: $enabled) {
            SettingLabel(title: L("Frosted background"), icon: "square.on.square")
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .toggleStyle(.switch).settingsRow()
        .accessibilityIdentifier("settings.frost")
    }
}

struct ColorThemeSetting: View {
    @Binding var selection: ColorTheme
    let demo: Bool
    @State private var showing = false
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var widthClass
    @Environment(\.dynamicTypeSize) private var textSize
    #endif

    var body: some View {
        Button { showing = true } label: {
            HStack(spacing: 10) {
                SettingLabel(title: L("Color theme"), icon: "paintpalette")
                Spacer()
                Circle().fill(selection.soft.gradient).frame(width: 16, height: 16)
                Text(selection.title).foregroundStyle(.secondary)
                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
            }
            .settingsRow()
        }
        .buttonStyle(PressFeedback())
        .accessibilityIdentifier("settings.theme")
        .sheet(isPresented: $showing) {
            ColorThemeGallery(selection: $selection, demo: demo)
                #if os(iOS)
                .presentationDetents(widthClass == .compact && !textSize.isAccessibilitySize
                                     ? [.height(570), .large] : [.large])
                .presentationDragIndicator(.visible)
                #endif
        }
    }
}

struct ColorThemeGallery: View {
    @Binding var selection: ColorTheme
    let demo: Bool
    @Environment(\.dismiss) private var dismiss
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var widthClass
    private var swatchHeight: CGFloat { widthClass == .regular ? 92 : 72 }
    #else
    private let swatchHeight: CGFloat = 72
    #endif
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(L("Color theme")).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                if demo { DemoTag() }
                Spacer()
                Button(L("Done")) { dismiss() }
                    .buttonStyle(PrimaryButton()).accessibilityIdentifier("theme.done")
            }.padding(20)
            ScrollView {
                VStack(spacing: 20) {
                    option(.mint)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12),
                                             count: textSize.isAccessibilitySize ? 2 : 3), spacing: 18) {
                        ForEach(ColorTheme.allCases.dropFirst(), id: \.self) { option($0) }
                    }
                }
                .padding(.horizontal, 20).padding(.bottom, 22).frame(maxWidth: 550)
            }
        }
        #if os(macOS)
        .frame(width: 500, height: 525)
        #endif
        .background(Mist())
        .environment(\.fommiTheme, selection)
        .tint(selection.accent(scheme))
    }

    private func option(_ theme: ColorTheme) -> some View {
        let selected = selection == theme
        return Button { selection = theme } label: {
            Group {
                if theme == .mint {
                    HStack(spacing: 12) {
                        swatch(theme).frame(width: 78, height: 48)
                        Text(theme.title).font(.headline)
                        Text(L("Default")).foregroundStyle(.secondary).font(.callout)
                        Spacer()
                        if selected { checkmark(theme) }
                    }
                    .padding(10).background(.primary.opacity(0.05), in: .rect(cornerRadius: 18))
                } else {
                    VStack(spacing: 8) {
                        swatch(theme).frame(height: swatchHeight)
                            .overlay(alignment: .topTrailing) {
                                if selected { checkmark(theme).padding(7) }
                            }
                            .overlay {
                                RoundedRectangle(cornerRadius: 14).strokeBorder(
                                    selected ? theme.accent(scheme) : .clear, lineWidth: 2)
                            }
                        Text(theme.title).font(.subheadline.weight(selected ? .bold : .medium))
                            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }.contentShape(.rect)
        }
        .buttonStyle(PressFeedback())
        .accessibilityLabel(theme.title)
        .animateLayout(selected)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("theme." + theme.rawValue)
    }

    private func checkmark(_ theme: ColorTheme) -> some View {
        Image(systemName: "checkmark.circle.fill").font(.title2)
            .symbolRenderingMode(.palette).foregroundStyle(.white, theme.strong)
            .background(.white, in: .circle).accessibilityHidden(true)
    }

    private func swatch(_ theme: ColorTheme) -> some View {
        Canvas { context, size in
            let w = size.width, h = size.height
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(
                Gradient(colors: [theme.soft, theme.glow.opacity(0.55)]), startPoint: .zero, endPoint: CGPoint(x: w, y: h)))
            context.fill(Path(ellipseIn: CGRect(x: w * 0.17, y: h * 0.2, width: h * 0.26, height: h * 0.26)),
                         with: .color(.white.opacity(0.8)))
            for (x, y, color) in [(0.14, 0.43, theme.strong.opacity(0.52)), (-0.35, 0.60, theme.strong)] {
                context.fill(Path(ellipseIn: CGRect(x: w * x, y: h * y, width: w * 1.36, height: h * 1.25)),
                             with: .color(color))
            }
        }.clipShape(.rect(cornerRadius: 14)).accessibilityHidden(true)
    }
}
