import SwiftUI

struct FeaturedComputers<Card: View>: View {
    let computers: [Computer]
    @ViewBuilder let card: (Computer) -> Card
    private let spacing: CGFloat = 14

    var body: some View {
        #if os(iOS)
        let phone = UIDevice.current.userInterfaceIdiom == .phone
        #endif
        ScrollView(.horizontal) {
            HStack(spacing: spacing) {
                ForEach(computers) { computer in
                    card(computer)
                        .containerRelativeFrame(.horizontal) { width, _ in
                            let standard: CGFloat = 256
                            #if os(iOS)
                            // Reserve the leading stroke and a gap before the half tile.
                            if phone { return min(standard, max(0, (width - 1 - spacing) / 1.5)) }
                            #endif
                            return standard
                        }
                }
            }
            .scrollTargetLayout()
            .padding(1)
        }
        .scrollIndicators(.hidden)
        .scrollTargetBehavior(.viewAligned)
    }
}

struct DeviceArt: View {
    @Environment(\.fommiTheme) private var theme
    let kind: DeviceKind
    var width: CGFloat = 62

    var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / 120, y: size.height / 88)
            func plate(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ r: Double,
                       _ colors: [Color], vertical: Bool = false) {
                let rect = CGRect(x: x, y: y, width: w, height: h)
                let path = Path(roundedRect: rect, cornerRadius: r, style: .continuous)
                let end = vertical ? CGPoint(x: x, y: y+h) : CGPoint(x: x+w, y: y)
                context.fill(path, with: .linearGradient(Gradient(colors: colors),
                                                          startPoint: .init(x: x, y: y), endPoint: end))
                context.stroke(path, with: .color(.black.opacity(0.19)), lineWidth: 0.8)
            }
            let silver: [Color] = [.gray, .white, .init(white: 0.76), .init(white: 0.91), .gray]
            let graphite: [Color] = [.init(white: 0.15), .init(white: 0.34), .init(white: 0.18)]
            switch kind {
            case .mini:
                plate(8, 35, 104, 31, 9, silver)
                let lid = Path { p in
                    p.move(to: .init(x: 8, y: 42))
                    p.addLine(to: .init(x: 15, y: 26))
                    p.addQuadCurve(to: .init(x: 27, y: 21), control: .init(x: 17, y: 21))
                    p.addLine(to: .init(x: 93, y: 21))
                    p.addQuadCurve(to: .init(x: 105, y: 26), control: .init(x: 103, y: 21))
                    p.addLine(to: .init(x: 112, y: 42))
                    p.addQuadCurve(to: .init(x: 104, y: 47), control: .init(x: 112, y: 47))
                    p.addLine(to: .init(x: 16, y: 47))
                    p.addQuadCurve(to: .init(x: 8, y: 42), control: .init(x: 8, y: 47))
                }
                context.fill(lid, with: .linearGradient(Gradient(colors: [.init(white: 0.74), .white]),
                                                       startPoint: .init(x: 60, y: 21), endPoint: .init(x: 60, y: 47)))
                plate(51, 30, 18, 8, 4, graphite)
                plate(94, 54, 3, 3, 1.5, [.white, .white])
            case .pc:
                plate(34, 6, 47, 77, 6, graphite)
                plate(43, 6, 42, 77, 5, [.init(white: 0.37), .init(white: 0.15)], vertical: true)
                for x in [58.0, 65.0] {
                    for y in [27.0, 34.0] { plate(x, y, 6, 6, 0.5, silver) }
                }
                for y in stride(from: 62.0, through: 76.0, by: 3) {
                    plate(48, y, 26, 1, 0.5, graphite)
                }
                plate(77, 73, 3, 3, 1.5, [.mint, .mint])
            case .laptop, .desktop:
                let top: Double = kind == .laptop ? 12 : 5
                if kind == .desktop {
                    plate(52, 54, 16, 25, 2, silver)
                    plate(39, 76, 42, 4, 2, silver)
                }
                plate(10, top, 100, 61, 5, [.init(white: 0.22), .black])
                let screen = CGRect(x: 13, y: top+3, width: 94, height: 55)
                context.fill(Path(roundedRect: screen, cornerRadius: 3),
                             with: .linearGradient(Gradient(colors: [theme.strong, theme.soft, .white, theme == .mint ? .init(red: 1, green: 0.82, blue: 0.72) : theme.glow]),
                                                   startPoint: .init(x: 18, y: 5), endPoint: .init(x: 82, y: 68)))
                if kind == .laptop { plate(2, 72, 116, 6, 3, silver) }
            }
        }
        .frame(width: width, height: width * 88 / 120)
        .shadow(color: .black.opacity(0.18), radius: width * 0.035, y: width * 0.035)
        .accessibilityHidden(true)
    }
}

struct ConnectionLabel: View {
    let model: Workspace
    let computer: Computer
    var dot = false

    var body: some View {
        let state = model.status(computer)
        HStack(spacing: 7) {
            if dot {
                Circle().fill(state.available ? Color.mintLeaf : Color.secondary.opacity(0.6))
                    .frame(width: 9, height: 9)
            } else {
                Image(systemName: state.symbol)
                    .foregroundStyle(state.available ? Color.mintLeaf : .secondary)
                    .frame(width: 21)
            }
            Text(state.text).lineLimit(2).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}
