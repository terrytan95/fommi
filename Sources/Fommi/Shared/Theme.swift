import SwiftUI

func L(_ key: String.LocalizationValue) -> String {
    #if SWIFT_PACKAGE
    String(localized: key, bundle: .module)
    #else
    String(localized: key)
    #endif
}

extension Color {
    static let mintLeaf = Color(red: 0.388, green: 0.722, blue: 0.643)
    static let pine = Color(red: 0.025, green: 0.39, blue: 0.31)
    static let ink = Color(red: 0.07, green: 0.17, blue: 0.155)
}

struct Mist: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var solid

    var body: some View {
        let dark = scheme == .dark
        ZStack {
            (dark ? Color(red: 0.085, green: 0.113, blue: 0.115) : Color(red: 0.973, green: 0.984, blue: 0.98))
            if !solid {
                RadialGradient(colors: [Color.mintLeaf.opacity(dark ? 0.13 : 0.22), .clear],
                               center: .topLeading, startRadius: 0, endRadius: 500)
                RadialGradient(colors: [Color.orange.opacity(dark ? 0.07 : 0.09), .clear],
                               center: .bottomTrailing, startRadius: 0, endRadius: 380)
            }
        }.ignoresSafeArea()
    }
}

struct Mascot: View {
    var size: CGFloat = 36
    var body: some View {
        Canvas { context, area in
            context.scaleBy(x: area.width / 100, y: area.height / 100)
            let square = Path(roundedRect: CGRect(x: 2, y: 2, width: 96, height: 96), cornerRadius: 29,
                              style: .continuous)
            let fill: GraphicsContext.Shading = .linearGradient(
                Gradient(colors: [Color(red: 0.68, green: 0.96, blue: 0.86),
                                  Color(red: 0.31, green: 0.84, blue: 0.69)]),
                startPoint: .init(x: 28, y: 0), endPoint: .init(x: 65, y: 100))
            context.fill(square, with: fill)
            context.stroke(square, with: .color(.mintLeaf), lineWidth: 2)
            for x in [30.0, 70.0] {
                context.fill(Path(ellipseIn: CGRect(x: x - 6.5, y: 39, width: 13, height: 16)), with: .color(.ink))
            }
            let smile = Path { path in
                path.move(to: CGPoint(x: 41, y: 61))
                path.addQuadCurve(to: CGPoint(x: 59, y: 61), control: CGPoint(x: 50, y: 70))
            }
            context.stroke(smile, with: .color(.ink), style: StrokeStyle(lineWidth: 4.8, lineCap: .round))
        }
        .frame(width: size, height: size)
        .shadow(color: .pine.opacity(0.17), radius: size * 0.08, y: size * 0.06)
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

struct PrimaryButton: ButtonStyle {
    @Environment(\.isEnabled) var enabled
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    var wide = false
    #if os(iOS)
    private var minimumHeight: CGFloat { 48 }
    #else
    private var minimumHeight: CGFloat { 36 }
    #endif

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold)).foregroundStyle(.white)
            .padding(.horizontal, 19).frame(maxWidth: wide ? .infinity : nil, minHeight: minimumHeight)
            .background(LinearGradient(colors: [Color(red: 0.08, green: 0.53, blue: 0.415), .pine],
                                       startPoint: .top, endPoint: .bottom), in: .capsule)
            .overlay(Capsule().stroke(.white.opacity(0.33), lineWidth: 1))
            .shadow(color: .pine.opacity(0.13), radius: 4, y: 3)
            .contentShape(.capsule)
            .opacity(enabled ? (configuration.isPressed ? 0.75 : 1) : 0.42)
            .scaleEffect(!reduceMotion && configuration.isPressed ? 0.98 : 1)
    }
}

extension View {
    @ViewBuilder func controlGlass(_ solid: Bool, radius: CGFloat = 20) -> some View {
        if solid {
            self.background(.background, in: .rect(cornerRadius: radius))
                .overlay(RoundedRectangle(cornerRadius: radius).stroke(.secondary.opacity(0.22)))
        } else {
            self.glassEffect(.regular, in: .rect(cornerRadius: radius))
        }
    }
}
