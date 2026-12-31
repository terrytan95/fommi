import SwiftUI

extension Color {
    static let leaf = Color(red: 0.388, green: 0.722, blue: 0.643)
    static let pine = Color(red: 0.025, green: 0.39, blue: 0.31)
}

// Static vector art keeps the extension independent of session and screen data.
struct ComputerArt: View {
    let kind: WidgetComputer.Kind

    var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / 120, y: size.height / 84)
            let silver: [Color] = [.gray, .white, Color(white: 0.76), Color(white: 0.91), .gray]
            let graphite: [Color] = [Color(white: 0.15), Color(white: 0.34), Color(white: 0.18)]
            func plate(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ r: Double,
                       _ colors: [Color], diagonal: Bool = false) {
                let rect = CGRect(x: x, y: y, width: w, height: h)
                let path = Path(roundedRect: rect, cornerRadius: r, style: .continuous)
                context.fill(path, with: .linearGradient(Gradient(colors: colors),
                    startPoint: CGPoint(x: x, y: y), endPoint: CGPoint(x: x+w, y: diagonal ? y+h : y)))
                context.stroke(path, with: .color(.black.opacity(0.19)), lineWidth: 0.8)
            }
            switch kind {
            case .mini:
                plate(9, 31, 102, 35, 10, silver)
                plate(9, 18, 102, 28, 11, [.gray, .white], diagonal: true)
                plate(50, 28, 20, 8, 4, graphite)
                plate(22, 53, 10, 4, 2, graphite)
                plate(38, 53, 10, 4, 2, graphite)
            case .pc:
                plate(32, 3, 52, 78, 7, graphite)
                plate(43, 3, 44, 78, 6, [Color(white: 0.4), Color(white: 0.12)], diagonal: true)
                for x in [56.0, 66.0] {
                    for y in [22.0, 32.0] { plate(x, y, 8, 8, 1, silver) }
                }
                for y in stride(from: 57.0, through: 73.0, by: 4) { plate(49, y, 30, 2, 1, graphite) }
            case .laptop, .desktop:
                let top: Double = kind == .laptop ? 10 : 2
                if kind == .desktop {
                    plate(52, 54, 16, 25, 2, silver)
                    plate(39, 76, 42, 4, 2, silver)
                }
                plate(10, top, 100, 61, 6, graphite)
                plate(14, top+4, 92, 53, 3, [.pine, .leaf, .white,
                                             Color(red: 1, green: 0.82, blue: 0.72)], diagonal: true)
                if kind == .laptop { plate(2, 71, 116, 6, 3, silver) }
            }
        }
        .shadow(color: .black.opacity(0.16), radius: 2, y: 2)
    }
}
