import SwiftUI

// A local illustration, rendered once per sample frame. Both surfaces share that CGImage.
struct DemoDesktop: View {
    let computer: Computer

    @MainActor static func render(for computer: Computer, resolution: Picture.Resolution) -> CGImage? {
        let content = DemoDesktop(computer: computer)
            .frame(width: 1600, height: 900).environment(\.colorScheme, .light)
        let renderer = ImageRenderer(content: content)
        switch resolution {
        case .hd: renderer.scale = 0.8
        case .auto, .fullHD: renderer.scale = 1.2
        case .qhd: renderer.scale = 1.6
        }
        return renderer.cgImage
    }

    var body: some View {
        ZStack {
            Wallpaper()
            VStack(spacing: 0) {
                HStack(spacing: 27) {
                    Image(systemName: "square.face.smiling.fill")
                    Text(L("Notes")).bold()
                    ForEach([L("File"), L("Edit"), L("View"), L("Window")], id: \.self) {
                        Text($0)
                    }
                    Spacer()
                    Image(systemName: "wifi")
                    Image(systemName: "magnifyingglass")
                    Text(L("Demo desktop")).bold()
                }.font(.system(size: 20)).padding(.horizontal, 26)
                    .frame(height: 42).background(.white.opacity(0.72))
                Spacer()
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 12) {
                        ForEach([Color.red, .orange, .green], id: \.self) { color in
                            Circle().fill(color).frame(width: 19, height: 19)
                        }
                        Spacer()
                        Text(L("Project notes")).font(.system(size: 22, weight: .semibold))
                        Spacer().frame(width: 320)
                    }.padding(.horizontal, 19).frame(height: 58)
                        .background(.linearGradient(colors: [.white, .gray.opacity(0.16)], startPoint: .top, endPoint: .bottom))
                    Divider()
                    VStack(alignment: .leading, spacing: 24) {
                        Text(L("A little room to focus.")).font(.system(size: 37, weight: .medium))
                        Text(computer.name).lineLimit(1)
                        Label(L("Local illustration · No remote input"), systemImage: "lock")
                            .font(.system(size: 23)).foregroundStyle(.secondary)
                    }.font(.system(size: 30)).padding(38)
                    Spacer()
                }
                .frame(width: 780, height: 418)
                .background(.white, in: .rect(cornerRadius: 20))
                .clipShape(.rect(cornerRadius: 20))
                .shadow(color: .black.opacity(0.27), radius: 26, y: 20)
                Spacer()
                HStack(spacing: 18) {
                    ForEach(Array(["face.smiling", "note.text", "paperplane.fill", "photo", "gearshape", "trash"].enumerated()),
                            id: \.offset) { index, symbol in
                        Image(systemName: symbol).font(.system(size: 32, weight: .medium))
                            .frame(width: 60, height: 60).foregroundStyle(.white)
                            .background([Color.blue, .orange, .cyan, .mint, .gray, .teal][index],
                                        in: .rect(cornerRadius: 15))
                    }
                }.padding(13).background(.white.opacity(0.44), in: .rect(cornerRadius: 26))
                    .padding(.bottom, 15)
            }.foregroundStyle(Color.ink)
        }
    }
}

struct Wallpaper: View {
    var body: some View {
        Canvas { context, size in
            let w = size.width, h = size.height
            func band(_ a: Double, _ b: Double, _ c: Double, _ d: Double, _ colors: [Color]) {
                let path = Path {
                    $0.move(to: .init(x: 0, y: a*h))
                    $0.addCurve(to: .init(x: w, y: d*h),
                                control1: .init(x: w*0.42, y: b*h), control2: .init(x: w*0.65, y: c*h))
                    $0.addLine(to: .init(x: w, y: h))
                    $0.addLine(to: .init(x: 0, y: h))
                    $0.closeSubpath()
                }
                context.fill(path, with: .linearGradient(Gradient(colors: colors), startPoint: .init(x: 0, y: h*0.18),
                                                          endPoint: .init(x: w*0.8, y: h)))
            }
            band(0, 0, 0, 0, [.init(red: 0.66, green: 0.92, blue: 0.85), .mintLeaf])
            band(0.27, 0.06, 0.92, 0.69, [.init(red: 0.32, green: 0.75, blue: 0.68), .teal])
            band(0.74, 0.42, 0.58, 0.13, [.mintLeaf, .init(red: 0.93, green: 0.97, blue: 0.91)])
            band(0.96, 0.93, 0.62, 0.37, [.mintLeaf, .init(red: 1, green: 0.87, blue: 0.8)])
            band(1.4, 1.24, 0.94, 0.71, [.white, .mintLeaf])
        }
    }
}
