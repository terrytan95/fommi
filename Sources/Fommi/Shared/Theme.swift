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
    enum Style { case badge, appIcon, template }
    var style: Style = .badge

    private static let arrow = Path { p in
        p.move(to: CGPoint(x: 17, y: 21))
        p.addQuadCurve(to: .init(x: 28, y: 14), control: .init(x: 16, y: 7))
        p.addLine(to: .init(x: 81, y: 43))
        p.addQuadCurve(to: .init(x: 79, y: 54), control: .init(x: 92, y: 50))
        p.addLine(to: .init(x: 65, y: 58))
        p.addQuadCurve(to: .init(x: 63.5, y: 62), control: .init(x: 61.5, y: 59))
        p.addLine(to: .init(x: 72, y: 75.5))
        p.addQuadCurve(to: .init(x: 70, y: 82.5), control: .init(x: 75, y: 80))
        p.addLine(to: .init(x: 63, y: 87))
        p.addQuadCurve(to: .init(x: 56, y: 85.5), control: .init(x: 58.5, y: 90))
        p.addLine(to: .init(x: 45, y: 69.5))
        p.addQuadCurve(to: .init(x: 40, y: 68), control: .init(x: 43, y: 66))
        p.addLine(to: .init(x: 30, y: 77))
        p.addQuadCurve(to: .init(x: 20, y: 73), control: .init(x: 20, y: 85))
        p.closeSubpath()
    }

    var body: some View {
        Canvas { context, bounds in
            context.scaleBy(x: bounds.width / 100, y: bounds.height / 100)
            if style == .template {
                context.translateBy(x: -9, y: -10)
                context.scaleBy(x: 1.18, y: 1.18)
            } else {
                let tile = Path(roundedRect: CGRect(x: 0, y: 0, width: 100, height: 100),
                                cornerRadius: style == .appIcon ? 0 : 23, style: .continuous)
                context.fill(tile, with: .linearGradient(Gradient(colors: [
                    Color(red: 0.8, green: 1, blue: 0.92),
                    Color(red: 0.53, green: 0.94, blue: 0.82),
                    Color(red: 0.31, green: 0.82, blue: 0.71)
                ]), startPoint: .zero, endPoint: CGPoint(x: 70, y: 110)))
                if style == .badge {
                    context.stroke(tile, with: .color(.white.opacity(0.48)), lineWidth: 1.2)
                }
            }
            let arrow = Self.arrow
            let small = size < 32 || style == .template
            if !small {
                context.drawLayer { layer in
                    layer.addFilter(.shadow(color: .black.opacity(0.24), radius: 3, y: 3))
                    layer.fill(arrow, with: .color(.white))
                    layer.stroke(arrow, with: .color(.white), lineWidth: 4)
                }
            }
            let black = Color(red: 0.045, green: 0.05, blue: 0.065)
            context.fill(arrow, with: .linearGradient(Gradient(colors: [
                Color(red: 0.15, green: 0.16, blue: 0.18), black
            ]), startPoint: .init(x: 25, y: 12), endPoint: .init(x: 53, y: 72)))
            if !small {
                let click = Path { p in
                    p.move(to: .init(x: 52, y: 19))
                    p.addLine(to: .init(x: 54, y: 13))
                    p.move(to: .init(x: 62, y: 23.5))
                    p.addLine(to: .init(x: 68.5, y: 18.5))
                }
                context.stroke(click, with: .color(black), style: .init(lineWidth: 3.6, lineCap: .round))
            }

            context.translateBy(x: 43, y: 45)
            context.rotate(by: .degrees(small ? -6 : -10))
            if style == .template { context.blendMode = .destinationOut }
            let eye: CGFloat = small ? 8.8 : 6.9
            for side: CGFloat in [-1, 1] {
                let x = side * (small ? 11.8 : 10.6) - eye / 2
                let oval = Path(ellipseIn: CGRect(x: x, y: small ? -9.6 : -7.5, width: eye, height: eye * 1.28))
                context.fill(oval, with: .color(.white))
                if !small {
                    let blush = Path(ellipseIn: CGRect(x: side * 14.2 - 3.9, y: 3, width: 7.8, height: 4.1))
                    context.fill(blush, with: .color(Color(red: 1, green: 0.59, blue: 0.57)))
                }
            }
            let smile = Path { p in
                let y: CGFloat = small ? 6.4 : 5
                let width: CGFloat = small ? 5 : 4.4
                p.move(to: .init(x: -width, y: y))
                p.addQuadCurve(to: .init(x: width, y: y), control: .init(x: 0, y: small ? 14 : 11))
            }
            context.stroke(smile, with: .color(.white), style: .init(lineWidth: small ? 4.5 : 3.0, lineCap: .round))
        }
        .frame(width: size, height: size)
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
