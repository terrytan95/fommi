import SwiftUI
import UIKit

// The external scene gets pixels only. The interactive window owns the sole viewer and input surface.
@MainActor
final class ExternalDisplay {
    static let shared = ExternalDisplay()
    private let store = ControllerStore.shared
    private weak var scene: UIWindowScene?
    private var source: ControllerStore.ExternalSource?
    private var window: UIWindow?
    private var windowID: UUID?

    func connect(_ scene: UIWindowScene) {
        guard scene.session.role == .windowExternalDisplayNonInteractive,
              scene.activationState == .foregroundActive else { return }
        if self.scene !== scene { hide() }
        self.scene = scene
        refresh()
    }

    func disconnect(_ scene: UIScene) {
        guard self.scene === scene else { return }
        hide()
        self.scene = nil
    }

    func resize(_ scene: UIWindowScene) {
        guard self.scene === scene else { return }
        if store.presentedID != nil { store.model.session.blur() }
        refresh()
    }

    func refresh() {
        guard let scene, scene.activationState == .foregroundActive,
              let next = store.externalSource else { hide(); return }
        let bounds = scene.effectiveGeometry.coordinateSpace.bounds
        guard !bounds.isEmpty, !bounds.isInfinite else { hide(); return }
        if let window, source == next, window.windowScene === scene, !window.isHidden {
            if window.frame != bounds { window.frame = bounds }
            return
        }
        hide()
        let display = UIWindow(windowScene: scene)
        let id = UUID()
        source = next
        windowID = id
        window = display
        display.frame = bounds
        display.backgroundColor = .black
        display.isUserInteractionEnabled = false
        let controller = UIHostingController(rootView: ExternalPicture(model: store.model, source: next, id: id))
        controller.view.backgroundColor = .black
        display.rootViewController = controller
        display.isHidden = false
    }

    // A retiring hosting controller can disappear after its replacement is already visible.
    func pictureVisible(_ visible: Bool, id: UUID) {
        guard id == windowID, let source else { return }
        let ready = visible && scene?.activationState == .foregroundActive && window?.windowScene === scene
            && window?.isHidden == false
        store.setExternalPicture(ready, id: id, source: source)
    }

    private func hide() {
        window?.rootViewController?.viewIfLoaded?.isHidden = true
        if let windowID { pictureVisible(false, id: windowID) }
        windowID = nil
        source = nil
        window?.isHidden = true
        window?.windowScene = nil
        window = nil
    }
}

final class ExternalDisplayDelegate: UIResponder, UIWindowSceneDelegate {
    func sceneDidBecomeActive(_ scene: UIScene) {
        if let scene = scene as? UIWindowScene { ExternalDisplay.shared.connect(scene) }
    }
    func windowScene(_ windowScene: UIWindowScene, didUpdateEffectiveGeometry previousEffectiveGeometry: UIWindowScene.Geometry) {
        ExternalDisplay.shared.resize(windowScene)
    }
    func sceneWillResignActive(_ scene: UIScene) { ExternalDisplay.shared.disconnect(scene) }
    func sceneDidEnterBackground(_ scene: UIScene) { ExternalDisplay.shared.disconnect(scene) }
    func sceneDidDisconnect(_ scene: UIScene) { ExternalDisplay.shared.disconnect(scene) }
}

private struct ExternalPicture: View {
    let model: Workspace
    let source: ControllerStore.ExternalSource
    let id: UUID

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { _ in
            ZStack {
                Color.black
                if ControllerStore.shared.externalSource == source,
                   let frame = model.session.media.currentDisplay(at: .now) {
                    GeometryReader { proxy in
                        let rect = Viewport(size: proxy.size, pixels: .init(width: frame.width, height: frame.height)).bounds
                        if !rect.isEmpty {
                            MobileFrame(model: model, frame: frame, size: rect.size, displayID: id)
                                .environment(\.controllerID, source.owner)
                                .position(x: rect.midX, y: rect.midY)
                                .onAppear { ExternalDisplay.shared.pictureVisible(true, id: id) }
                                .onDisappear { ExternalDisplay.shared.pictureVisible(false, id: id) }
                        }
                    }
                }
                if model.demo {
                    DemoTag().padding().frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            }
        }.ignoresSafeArea().privacySensitive()
    }
}

struct ResetZoom: View {
    let session: Session
    var coverage = CGSize(width: 1, height: 1)

    var body: some View {
        if session.transform.scale > 1 {
            Button { session.blur(); session.transform = PictureTransform().fitting(coverage) } label: {
                Label(L("Reset zoom"), systemImage: "arrow.down.right.and.arrow.up.left")
                    .padding(10).background(.thinMaterial, in: .capsule)
            }.padding(6).accessibilityIdentifier("session.resetZoom")
        }
    }
}

struct MobileFrame: View {
    let model: Workspace
    let frame: DisplayFrame
    let size: CGSize
    var coverage = CGSize(width: 1, height: 1)
    var displayID: UUID?
    private var interactive: Bool { displayID == nil }
    var inputSuspended = false
    @Environment(\.displayScale) private var displayScale
    @Environment(\.controllerID) private var controllerID

    var body: some View {
        let transform = model.session.transform.fitting(coverage)
        let local = model.session.canControl && (model.controls.touch == .trackpad || !interactive)
        let key = model.session.key
        let active = !model.demo && size.width > 0 && size.height > 0
            && ControllerStore.shared.ownsPicture(displayID, owner: controllerID, stream: key)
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
                if interactive { ResetZoom(session: model.session, coverage: coverage) }
            }.clipped()
            .onChange(of: coverage, initial: true) { _, value in
                guard interactive else { return }
                let next = model.session.transform.fitting(value)
                if model.session.transform != next { model.session.transform = next }
            }
            .task(id: viewport) {
                guard let viewport, let key else { return }
                // Avoid restarting the host capture for every intermediate pinch size.
                if transform.scale > 1 { try? await Task.sleep(for: .milliseconds(250)) }
                guard !Task.isCancelled, ControllerStore.shared.ownsPicture(displayID, owner: controllerID, stream: key),
                      model.session.media.currentDisplay(at: .now) != nil else { return }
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
