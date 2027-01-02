import AppKit
import SwiftUI
import Foundation
import Testing
@testable import Fommi

@MainActor @Test func addAndCodeFitNativeSheets() throws {
    let suite = "Fommi.test.layout." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let model = Workspace(storage: defaults)
    model.endSetup()
    model.panel = .computer(nil)
    // Use a closed window and a test address so no discovery or session starts.
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 520),
                          styleMask: .borderless, backing: .buffered, defer: true)
    let code = NSHostingView(rootView: ShowControlCode(model: model).padding(20).frame(width: 470))
    window.contentView = code
    #expect(code.fittingSize.width == 470 && code.fittingSize.height < 560)
    let local = try DeviceIdentity().credentials().fingerprint
    let controller = try DeviceIdentity().credentials().fingerprint
    model.trustStore = TestTrust()
    model.incoming = Comparison(host: local, controller: controller, requestingTrust: true)
    for scheme in [ColorScheme.light, .dark] {
        let add = ComputerEditor(model: model, computer: nil)
        let enter = CodeEntry(model: model, initial: "studio-mac.local", back: {}).frame(width: 610)
        let show = ShowControlCode(model: model).frame(width: 418)
        let pairing = PairingInviteView(model: model).frame(width: 418)
        let approval = PairingCard(model: model, incoming: true).frame(width: 418)
        for sheet in [AnyView(add), AnyView(enter), AnyView(show), AnyView(pairing), AnyView(approval)] {
            let root = NSHostingView(rootView: sheet.padding(26).background(Mist())
                .modifier(FommiColors(model: model)).environment(\.colorScheme, scheme))
            window.contentView = root
            let size = root.fittingSize
            #expect((450...680).contains(size.width))
            #expect((220...570).contains(size.height))
        }
    }
    model.host.permissions[.input] = .available
    for name in ["Studio Mac", String(repeating: "电", count: 32)] {
        model.incoming = Comparison(host: local, controller: controller, deviceName: name, requestNumber: "1234 5678")
        let attended = NSHostingView(rootView: PairingCard(model: model, incoming: true)
            .buttonStyle(.glass).padding(26).frame(width: 470))
        window.contentView = attended
        #expect(attended.fittingSize.width == 470 && attended.fittingSize.height < 520)
        model.incoming = Comparison(host: local, controller: controller, requestingTrust: true, deviceName: name)
        let card = PairingCard(model: model, incoming: true).padding(26).frame(width: 470)
        let view = NSHostingView(rootView: card)
        window.contentView = view
        let size = view.fittingSize
        #expect(size.width == 470 && size.height < 410)
    }
    window.contentView = nil
    #expect(model.session.target == nil && model.controlCode == nil && !window.isVisible)
}

@MainActor
@Test func brandArtworkFollowsAppearance() throws {
    for scheme in [ColorScheme.light, .dark] {
        let mark = Mascot(size: 64).environment(\.colorScheme, scheme)
        let image = try #require(ImageRenderer(content: mark).cgImage)
        let pixels = NSBitmapImageRep(cgImage: image)
        let field = try #require(pixels.colorAt(x: 47, y: 48)?.usingColorSpace(.sRGB))
        #expect(field.alphaComponent > 0.99)
        #expect((field.greenComponent < 0.5) == (scheme == .dark))
    }
}

@MainActor
@Test func demoFrameCoversEntireViewport() throws {
    let computer = Computer(name: "Test", addresses: ["test.invalid"], kind: .desktop)
    let frame = try #require(DemoDesktop.render(for: computer, resolution: .fullHD))
    let mask = try #require(CGContext(data: nil, width: 144, height: 90, bitsPerComponent: 8,
                                     bytesPerRow: 144 * 4, space: CGColorSpaceCreateDeviceRGB(),
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    mask.draw(frame, in: CGRect(x: 0, y: 0, width: 144, height: 90))
    let bytes = try #require(mask.data)
    let rgba = UnsafeRawBufferPointer(start: bytes, count: 144 * 90 * 4)
    let holes = stride(from: 3, to: rgba.count, by: 4).count(where: { rgba[$0] < 250 })
    #expect(holes == 0)
}

@MainActor
@Test func demoResolutionChangesSharedPixelsButNeverInventsFPS() throws {
    let model = Workspace(demoAt: .now)
    model.connect(model.library.favorites[0])
    model.session.showPreview(true)
    let first = try #require(model.session.preview)
    #expect(first.width == 1920 && first.height == 1080)
    model.applyDemoPicture(.init(resolution: .auto, rate: .sixty))
    #expect(model.session.preview === first)
    model.applyDemoPicture(.init(resolution: .hd, rate: .sixty))
    let second = try #require(model.session.preview)
    #expect(second.width == 1280 && second.height == 720)
    #expect(model.session.picture.applied?.rate == .sixty)
    #expect(model.session.media.frame === second && model.session.picture.measuredFPS == nil)
    model.applyDemoPicture(.init(resolution: .qhd, rate: .sixty))
    #expect(model.session.preview !== second && model.session.picture.applied?.rate == .sixty)
    model.applyDemoPicture(.init(resolution: .qhd, rate: .thirty))
    #expect(model.session.preview?.width == 2560 && model.session.preview?.height == 1440)
}

@Test func highDetail4KFrameFitsTheBoundedWire() async throws {
    let width = 3840, height = 2160
    let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                         bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(),
                                         bitmapInfo: CGImageAlphaInfo.none.rawValue))
    let pixels = try #require(context.data)
    // Use a deterministic high-entropy test chart instead of a desktop.
    var state: UInt64 = 7
    for i in 0..<(height * context.bytesPerRow / 8) {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        pixels.storeBytes(of: state, toByteOffset: i * 8, as: UInt64.self)
    }
    let image = try #require(context.makeImage())
    let encoded = try await FrameCodec.encode(image)
    #expect(encoded.count <= Packet.maxImage)
    let decoded = try await FrameCodec.decode(encoded, resolution: .r3840x2160)
    #expect(decoded.width == width && decoded.height == height)
    await #expect(throws: Problem.incompatible) { _ = try await FrameCodec.decode(encoded, resolution: .qhd) }
}

@Test func onlySystemPopoverFollowsMenuBarAcrossSpaces() {
    let retained: NSWindow.CollectionBehavior = [.transient, .fullScreenAuxiliary, .ignoresCycle]
    let original = retained.union(.moveToActiveSpace)
    #expect(FommiApp.popoverBehavior(original, preview: true) == original)
    #expect(FommiApp.popoverBehavior(original, preview: false) == retained.union(.canJoinAllSpaces))
    #expect(FommiApp.popoverBehavior([], preview: false) == .canJoinAllSpaces)
}

@MainActor @Test func trustedDevicesHasAFullHeightHeader() {
    let model = Workspace(demoAt: .now)
    let row = NSHostingView(rootView: TrustedDevices(model: model).frame(width: 510)
        .modifier(FommiColors(model: model)))
    #expect(row.fittingSize == CGSize(width: 510, height: 48))
}

@MainActor @Test func settingsWarnAboutExpiryBeforeConnecting() async throws {
    let suite = "Fommi.test.expiry." + UUID().uuidString
    let storage = try #require(UserDefaults(suiteName: suite))
    defer { storage.removePersistentDomain(forName: suite) }
    let model = Workspace(storage: storage)
    model.pairingStore = try TemporaryVault()
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 200),
                          styleMask: .borderless, backing: .buffered, defer: true)
    let view = NSHostingView(rootView: IdentityNotice(model: model).frame(width: 320))
    window.contentView = view
    defer { window.contentView = nil }
    await model.refreshIdentityStatus()
    #expect(!model.identityExpiring && view.fittingSize.height == 0)
    for days in [5 * 365 - 25, 5 * 365 + 1] {
        await model.refreshIdentityStatus(at: Date().addingTimeInterval(Double(days) * 86400))
        #expect(model.identityExpiring)
        try await waitFor { view.fittingSize.height > 0 }
    }
    #expect(model.session.target == nil && model.library.computers.isEmpty)
    let demo = Workspace(demoAt: .now)
    demo.pairingStore = model.pairingStore
    await demo.refreshIdentityStatus(at: .distantFuture)
    #expect(!demo.identityExpiring)
}

@MainActor @Test func settingsRowsShareOneHeight() {
    let model = Workspace(demoAt: .now)
    let rows = [
        AnyView(SettingLine(title: L("Appearance"), icon: "circle.lefthalf.filled", id: "appearance") {
            AppearancePicker(selection: .constant(.system)).labelsHidden()
        }),
        AnyView(ColorThemeSetting(selection: .constant(.mint), demo: true)),
        AnyView(FrostSetting(enabled: .constant(true))),
        AnyView(TransportSetting(mode: .constant(.quic))),
        AnyView(SettingLine(title: L("Language"), icon: "globe", id: "language") {
            LanguagePicker(selection: .constant(.system)).labelsHidden().controlSize(.large)
        }),
        AnyView(SettingsLink(title: L("Default picture settings"), icon: "slider.horizontal.3") {}),
        AnyView(SettingsLink(title: L("Pair a mobile device"), icon: "qrcode") {}.disabled(true)),
        AnyView(SnapshotSetting(snapshots: model.snapshots))
    ]
    let window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: true)
    defer { window.contentView = nil }
    for width in [CGFloat(530), 656] {
        for row in rows {
            let host = NSHostingView(rootView: row.frame(width: width).modifier(FommiColors(model: model)))
            window.contentView = host
            #expect(host.fittingSize.height == 48)
        }
    }
}

@MainActor @Test func glassButtonKeepsDeviceMenuSize() throws {
    let model = Workspace(demoAt: .now)
    let computer = try #require(model.library.computers.first)
    let menu = DeviceMenu(model: model, computer: computer).modifier(FommiColors(model: model))
    let host = NSHostingView(rootView: menu)
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 44, height: 44),
                          styleMask: .borderless, backing: .buffered, defer: true)
    window.contentView = host
    defer { window.contentView = nil }
    host.layoutSubtreeIfNeeded()
    let size = host.fittingSize
    #expect(size.width >= 26 && size.height >= 26)
}

@MainActor @Test func incomingTitleUsesWindowBackground() throws {
    let model = Workspace(demoAt: .now)
    model.host.guests = [.init(name: "iPad", canControl: true)]
    for scheme in [ColorScheme.light, .dark] {
        let title = Incoming(model: model).padding(.leading, 86).frame(width: 820)
            .environment(\.colorScheme, scheme)
        let pixels = NSBitmapImageRep(cgImage: try #require(ImageRenderer(content: title).cgImage))
        let middle = try #require(pixels.colorAt(x: 550, y: pixels.pixelsHigh / 2))
        #expect(middle.alphaComponent == 0)
        #expect(NSHostingView(rootView: title).fittingSize.height >= 36)
    }
}

@MainActor @Test func quickPanelBoundsLongListsAndSharingRequests() {
    let model = Workspace(demoAt: .now)
    for index in 1...2 {
        let computer = Computer(name: "Computer \(index)", addresses: ["extra-\(index).invalid"], kind: .desktop)
        model.library.computers.append(computer)
        model.library.toggleFavorite(computer.id)
    }
    model.host.guests = [.init(name: "iPad", canControl: true), .init(name: "Mac", canControl: false)]
    #expect(model.library.quickList(showing: nil).count == 5)
    let panel = QuickPanel(model: model, app: FommiApp()).modifier(FommiColors(model: model))
    let size = NSHostingView(rootView: panel).fittingSize
    #expect(size.width == 348 && (500...580).contains(size.height))
}

@MainActor private func background(in view: NSView, material: NSVisualEffectView.Material) -> NSVisualEffectView? {
    if let glass = view as? NSVisualEffectView, glass.material == material { return glass }
    for child in view.subviews {
        if let glass = background(in: child, material: material) { return glass }
    }
    return nil
}

@MainActor @Test func frostedBackgroundPersistsAndRespectsSystemTransparency() throws {
    let suite = "Fommi.test.frost." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let model = Workspace(storage: defaults)
    #expect(!model.frostedBackground)
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 300),
                          styleMask: .borderless, backing: .buffered, defer: true)
    for enabled in [false, true, false] {
        model.frostedBackground = enabled
        let demo = Workspace(demoAt: .now, frostedBackground: enabled)
        demo.frostedBackground.toggle()
        #expect(Workspace(storage: defaults).frostedBackground == enabled)
        let root = NSHostingView(rootView: Mist().modifier(FommiColors(model: model)))
        window.contentView = root
        root.layoutSubtreeIfNeeded()
        let glass = background(in: root, material: .underWindowBackground)
        if enabled && !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency {
            #expect(glass?.blendingMode == .behindWindow && glass?.state == .active)
        } else {
            #expect(glass == nil)
        }
    }
    window.contentView = nil
    #expect(defaults.data(forKey: Workspace.storageKey) == nil)
}

@MainActor @Test func quickListAndPeekUseActiveWindowGlass() throws {
    let model = Workspace(demoAt: .now)
    let app = FommiApp()
    for connected in [false, true] {
        if connected { model.connect(model.library.favorites[0]) }
        #expect(model.session.established == connected)
        let root = NSHostingView(rootView: QuickPanel(model: model, app: app).modifier(FommiColors(model: model)))
        let size = root.fittingSize
        #expect(size.width == 348 && size.height <= 580)
        root.frame = NSRect(origin: .zero, size: size)
        root.layoutSubtreeIfNeeded()
        if NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency {
            #expect(background(in: root, material: .popover) == nil)
            continue
        }
        let glass = try #require(background(in: root, material: .popover))
        #expect(glass.blendingMode == .behindWindow)
        #expect(glass.state == .active)
    }
}

@MainActor @Test func colorThemesRenderDistinctSurfacesAndLegibleActions() throws {
    func luminance(_ color: Color) -> Double {
        let rgb = color.resolve(in: EnvironmentValues())
        return 0.2126 * Double(rgb.linearRed) + 0.7152 * Double(rgb.linearGreen) + 0.0722 * Double(rgb.linearBlue)
    }
    #expect(ColorTheme.allCases.count == 10)
    for scheme in [ColorScheme.light, .dark] {
        var samples = Set<Int>()
        for theme in ColorTheme.allCases {
            let view = Mist().frame(width: 240, height: 180)
                .environment(\.fommiTheme, theme).environment(\.colorScheme, scheme)
            let image = try #require(ImageRenderer(content: view).cgImage)
            let pixel = try #require(NSBitmapImageRep(cgImage: image).colorAt(x: 32, y: 30)?.usingColorSpace(.sRGB))
            samples.insert(Int(pixel.redComponent * 255) * 65536 +
                           Int(pixel.greenComponent * 255) * 256 + Int(pixel.blueComponent * 255))
            if theme != .mint {
                let base = luminance(theme.surface(scheme))
                let text = luminance(theme.accent(scheme))
                #expect((max(base, text) + 0.05) / (min(base, text) + 0.05) >= 4.5)
            }
            #expect(1.05 / (luminance(theme.strong) + 0.05) >= 4.5)
        }
        #expect(samples.count == ColorTheme.allCases.count)
    }
}

@MainActor @Test func remoteArrowUsesBlackFillAtPointerAndLeavesNoRing() throws {
    let cursor = RemoteArrow(point: CGPoint(x: 0.5, y: 0.5)).frame(width: 64, height: 64)
    let image = try #require(ImageRenderer(content: cursor).cgImage)
    let rep = NSBitmapImageRep(cgImage: image)
    let fill = try #require(rep.colorAt(x: 35, y: 40)?.usingColorSpace(.sRGB))
    #expect(fill.alphaComponent > 0.95 && fill.redComponent < 0.05 &&
            fill.greenComponent < 0.05 && fill.blueComponent < 0.05)
    #expect(rep.colorAt(x: 25, y: 32)?.alphaComponent == 0)
}

@MainActor @Test func streamSurfaceFitsNativeSessionAndClearsOnDisconnect() throws {
    let workspace = Workspace(demoAt: .now)
    workspace.connect(workspace.library.favorites[0])
    let panel = NSHostingView(rootView: SessionPicture(model: workspace).padding(18).frame(width: 334))
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 282, height: 620),
                          styleMask: .borderless, backing: .buffered, defer: true)
    window.contentView = panel
    #expect(panel.fittingSize.width == 334 && panel.fittingSize.height < 620 && !window.isVisible)
    let frame = DisplayFrame(try testScreenPixels())
    let view = NSHostingView(rootView: VideoSurface(frame: frame, cursor: .init(x: 0.4, y: 0.5))
        .frame(width: 640, height: 360))
    window.contentView = view
    view.layoutSubtreeIfNeeded()
    #expect(view.fittingSize == CGSize(width: 640, height: 360))
    let session = Session(demo: false)
    let key = try #require(session.begin(UUID(), preferences: Picture()))
    _ = session.receive(frame, token: key, identityVerified: true, inputAllowed: false, video: .hevc)
    #expect(session.media.currentDisplay(at: .now) === frame)
    for i in 0...60 {
        session.measurements = StreamReport(mbps: 12, encodeMS: 5, decodeMS: 4, roundTripMS: 8,
                                            jitterMS: 1, decodedFPS: Double(i), shownFPS: 55, presentMS: 11,
                                            pathNote: L("QUIC paused after loss"))
    }
    #expect(session.recentFPS.count == 60 && session.recentFPS.first == 1)
    let report = try #require(session.measurements)
    for scheme in [ColorScheme.light, .dark] {
        let details = NSHostingView(rootView: StreamDiagnostics(report: report, history: session.recentFPS)
            .frame(width: 236).environment(\.colorScheme, scheme))
        window.contentView = details
        details.layoutSubtreeIfNeeded()
        #expect(details.fittingSize.width == 236 && (120...320).contains(details.fittingSize.height))
    }
    session.invalidate(key, reason: .revoked)
    #expect(session.media.display == nil && session.recentFPS.isEmpty)
    window.contentView = nil
}

@Test func zoomedUHDRenderingMatchesTouchCoordinates() {
    let source = CGSize(width: 3840, height: 2160)
    let target = CGSize(width: 2266, height: 1488)
    var zoom = PictureTransform().fitting(CGSize(width: 1.17, height: 1))
    let anchor = CGPoint(x: 0.21, y: 0.74)
    zoom.zoom(by: 2, at: anchor)
    let input = zoom.imagePoint(anchor)
    let pixel = CGPoint(x: input.x * source.width, y: (1 - input.y) * source.height)
    let mapped = pixel.applying(zoom.videoMapping(source: source, target: target))
    #expect(abs(mapped.x - anchor.x * target.width) < 0.01)
    #expect(abs(mapped.y - (1 - anchor.y) * target.height) < 0.01)
}

@MainActor @Test func pictureSettingsFitCompactAndDesktopLayouts() throws {
    let model = Workspace(demoAt: .now)
    let id = try #require(model.library.favorites.first)
    model.connect(id)
    let before = model.session.key
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 470, height: 640),
                          styleMask: .borderless, backing: .buffered, defer: true)
    for scheme in [ColorScheme.light, .dark] {
        for preset in StreamQuality.allCases {
            model.streamQuality = preset
            let panel = NSHostingView(rootView: SessionPicture(model: model).padding(16)
                .frame(width: 282).environment(\.colorScheme, scheme))
            window.contentView = panel
            #expect((390...620).contains(panel.fittingSize.height))
        }
        for item in [nil, model.library.computer(id)] {
            let sheet = NSHostingView(rootView: PictureEditor(model: model, computer: item)
                .padding(26).frame(width: 470).environment(\.colorScheme, scheme))
            window.contentView = sheet
            #expect((270...580).contains(sheet.fittingSize.height))
        }
    }
    #expect(!window.isVisible && model.session.key == before && model.session.picture.measuredFPS == nil)
    window.contentView = nil
}

@MainActor @Test func switchingLibraryPagesKeepsTheLiveSessionAndLayout() throws {
    let model = Workspace(demoAt: .now)
    model.connect(try #require(model.library.favorites.first))
    let key = try #require(model.session.key)
    let app = FommiApp()
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 820, height: 600),
                          styleMask: .borderless, backing: .buffered, defer: true)
    defer { window.contentView = nil }
    let view = NSHostingView(rootView: HStack(spacing: 0) {
        LibraryNavigation(model: model).frame(width: 200)
        LibraryPage(model: model, app: app)
    })
    window.contentView = view
    for section in [SectionID.recent, .favorites, .all, .recent] {
        model.navigate(section)
        view.layoutSubtreeIfNeeded()
        #expect(model.section == section && !model.canvas && model.session.key == key)
        #expect(view.frame.size == CGSize(width: 820, height: 600))
    }
    model.openSession()
    #expect(model.canvas && model.session.key == key && !window.isVisible)
}

@MainActor @Test func sessionButtonsFitMinimumWindowWithoutChangingSession() throws {
    let model = Workspace(demoAt: .now)
    model.connect(try #require(model.library.favorites.first))
    let key = model.session.key
    let app = FommiApp()
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 820, height: 600),
                          styleMask: .borderless, backing: .buffered, defer: true)
    for scheme in [ColorScheme.light, .dark] {
        model.pictureOpen = scheme == .dark
        model.drawerOpen = scheme == .dark
        let view = NSHostingView(rootView: MacSession(model: model, app: app)
            .modifier(FommiColors(model: model)).environment(\.colorScheme, scheme))
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        #expect(view.fittingSize.width <= 820)
        #expect(view.fittingSize.height <= 600)
        #expect(!window.isVisible && model.session.key == key && model.session.phase == .connected)
    }
    window.contentView = nil
}

@MainActor @Test func settingsScrollWithoutAVisibleScroller() throws {
    let model = Workspace(demoAt: .now)
    model.navigate(.settings)
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 560),
                          styleMask: .borderless, backing: .buffered, defer: true)
    let host = NSHostingView(rootView: MacSettings(model: model, app: FommiApp()))
    window.contentView = host
    defer { window.contentView = nil }
    host.layoutSubtreeIfNeeded()
    func findScroll(_ view: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView { return scroll }
        for child in view.subviews {
            if let scroll = findScroll(child) { return scroll }
        }
        return nil
    }
    let scroll = try #require(findScroll(host))
    #expect(!scroll.hasVerticalScroller)
    let clip = scroll.contentView
    #expect(clip.documentRect.height > clip.bounds.height)
    let start = clip.bounds.origin
    clip.scroll(to: CGPoint(x: start.x, y: start.y + 80))
    #expect(clip.bounds.origin.y > start.y)
}
