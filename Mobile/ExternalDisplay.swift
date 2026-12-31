import SwiftUI
import UIKit

// The external scene gets pixels only. The interactive window owns the sole viewer and input surface.
@MainActor @Observable
final class ExternalDisplay {
    static let shared = ExternalDisplay()
    private(set) var presenting = false
    @ObservationIgnored private weak var scene: UIWindowScene?
    @ObservationIgnored private weak var source: Workspace?
    @ObservationIgnored private var window: UIWindow?

    func connect(_ scene: UIWindowScene) {
        guard scene.session.role == .windowExternalDisplayNonInteractive else { return }
        if self.scene !== scene { hide() }
        self.scene = scene
        refresh()
    }

    func disconnect(_ scene: UIScene) {
        guard self.scene === scene else { return }
        hide()
        self.scene = nil
    }

    func setSource(_ model: Workspace?) {
        if source !== model { hide() }
        source = model
        refresh()
    }

    private func refresh() {
        guard let scene, let source, source.canvas, source.controls.externalDisplay,
              source.session.phase == .connected else { hide(); return }
        guard window == nil else { return }
        let display = UIWindow(windowScene: scene)
        display.rootViewController = UIHostingController(rootView: ExternalPicture(model: source))
        display.isUserInteractionEnabled = false
        display.isHidden = false
        window = display
        source.session.blur()
        source.session.viewportPixels = nil
        presenting = display.windowScene === scene && !display.isHidden
    }

    private func hide() {
        if presenting { source?.session.blur() }
        presenting = false
        window?.isHidden = true
        window?.windowScene = nil
        window = nil
    }
}

final class ExternalDisplayDelegate: UIResponder, UIWindowSceneDelegate {
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        if let scene = scene as? UIWindowScene { ExternalDisplay.shared.connect(scene) }
    }
    func sceneWillEnterForeground(_ scene: UIScene) {
        if let scene = scene as? UIWindowScene { ExternalDisplay.shared.connect(scene) }
    }
    func sceneDidEnterBackground(_ scene: UIScene) { ExternalDisplay.shared.disconnect(scene) }
    func sceneDidDisconnect(_ scene: UIScene) { ExternalDisplay.shared.disconnect(scene) }
}

private struct ExternalPicture: View {
    let model: Workspace

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { _ in
            ZStack {
                Color.black
                if model.canvas, model.controls.externalDisplay, model.session.phase == .connected,
                   let frame = model.session.media.currentDisplay(at: .now) {
                    GeometryReader { proxy in
                        let rect = Viewport(size: proxy.size, pixels: .init(width: frame.width, height: frame.height)).bounds
                        MobileFrame(model: model, frame: frame, size: rect.size, interactive: false)
                            .position(x: rect.midX, y: rect.midY)
                    }
                }
                if model.demo {
                    DemoTag().padding().frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            }
        }.ignoresSafeArea().privacySensitive()
    }
}

struct MobileFrame: View {
    let model: Workspace
    let frame: DisplayFrame
    let size: CGSize
    var coverage = CGSize(width: 1, height: 1)
    var interactive = true
    var inputSuspended = false
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        let transform = model.session.transform.fitting(coverage)
        let local = model.session.canControl && (model.controls.touch == .trackpad || !interactive)
        let active = interactive != ExternalDisplay.shared.presenting && model.session.phase == .connected && !model.demo
        let viewport = active ? size.applying(.init(scaleX: displayScale * transform.magnification.width,
                                                   y: displayScale * transform.magnification.height)) : nil
        VideoSurface(frame: frame, cursor: local ? nil : model.session.remoteCursor, transform: transform)
            .frame(width: size.width, height: size.height)
            .accessibilityHidden(true)
            .overlay {
                if local {
                    RemoteArrow(point: transform.viewPoint(model.session.pointer.point))
                }
                if interactive && !inputSuspended { RemoteSurface(model: model, coverage: coverage) }
            }
            .overlay(alignment: .bottomTrailing) {
                if interactive && transform.scale > 1 {
                    Button { model.session.blur(); model.session.transform = PictureTransform().fitting(coverage) } label: {
                        Label(L("Reset zoom"), systemImage: "arrow.down.right.and.arrow.up.left")
                            .padding(10).background(.thinMaterial, in: .capsule)
                    }.padding(6).accessibilityIdentifier("session.resetZoom")
                }
            }.clipped()
            .onChange(of: coverage, initial: true) { _, value in
                guard interactive else { return }
                let next = model.session.transform.fitting(value)
                if model.session.transform != next { model.session.transform = next }
            }
            .task(id: viewport) {
                guard let viewport, let key = model.session.key else { return }
                // Avoid restarting the host capture for every intermediate pinch size.
                if transform.scale > 1 { try? await Task.sleep(for: .milliseconds(250)) }
                guard !Task.isCancelled, model.session.key == key, model.session.phase == .connected,
                      interactive != ExternalDisplay.shared.presenting else { return }
                model.session.viewportPixels = viewport
            }
    }
}

#if FOMMI_SCENE_ACCESSORY
@available(iOS 27, *)
struct DisplayAccessory: UIViewControllerRepresentable {
    let enabled: Bool
    final class Registration: UIViewController {
        var display: UISceneAccessoryRegistration?
        override func viewDidLoad() {
            super.viewDidLoad()
            let configuration = UISceneConfiguration()
            configuration.delegateClass = ExternalDisplayDelegate.self
            display = registerSceneAccessory(.externalNonInteractive(sceneConfiguration: configuration))
        }
    }
    func makeUIViewController(context: Context) -> Registration { Registration() }
    func updateUIViewController(_ controller: Registration, context: Context) {
        controller.loadViewIfNeeded()
        controller.display?.isEnabled = enabled
    }
    static func dismantleUIViewController(_ controller: Registration, coordinator: ()) {
        if let display = controller.display { controller.unregisterSceneAccessory(display) }
        controller.display = nil
    }
}
#endif
