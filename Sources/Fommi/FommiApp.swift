import AppKit
import SwiftUI

@main @MainActor
final class FommiApp: NSObject, NSApplicationDelegate, NSWindowDelegate, NSPopoverDelegate {
    private var window: NSWindow!
    private var item: NSStatusItem!
    private var popover: NSPopover?
    private var previewFromWindow = false
    let updates = SoftwareUpdates()

    var canInstallUpdate: Bool {
        model.canToggleDemo && !model.demo && !model.storageError && !model.startingHost &&
        model.incoming == nil && model.panel == nil && model.setup == nil && model.deletingDevice == nil &&
        model.pendingSwitch == nil && window.attachedSheet == nil
    }

    private lazy var standard = Workspace()
    private var model: Workspace!
    private var demoItem: NSMenuItem!
    private var appearanceObserver: NSKeyValueObservation?
    private var indicatorGeneration = UUID()
    private var accountMonitor: Task<Void, Never>?
    private lazy var darkIcon = Bundle.main.url(forResource: "Fommi-Dark", withExtension: "icns")
        .flatMap(NSImage.init(contentsOf:))

    static func main() {
        let app = NSApplication.shared
        let delegate = FommiApp()
        app.setActivationPolicy(.regular)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let startDemo = CommandLine.arguments.contains("--demo")
        model = startDemo ? Workspace(demoAt: .now) : standard
        model.resumeSetup(recheckingInput: CommandLine.arguments.contains("--recheck-input"))
        // The Dock still needs system appearance changes while the main window is closed.
        appearanceObserver = NSApp.observe(\.effectiveAppearance, options: [.initial, .new]) { [weak self] _, _ in
            Task { @MainActor in
                let dark = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                NSApp.applicationIconImage = dark ? self?.darkIcon : nil
            }
        }
        NSWindow.allowsAutomaticWindowTabbing = false
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1060, height: 730),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                          backing: .buffered, defer: false)
        updateWindowMotion()
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.collectionBehavior = [.fullScreenPrimary]
        window.delegate = self
        window.minSize = .init(width: 820, height: 600)
        window.center()
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            let renderer = ImageRenderer(content: MenuBarMark())
            renderer.scale = 2
            let icon = renderer.nsImage ?? NSImage(systemSymbolName: "cursorarrow", accessibilityDescription: "Fommi")
            icon?.size = NSSize(width: 18, height: 18)
            icon?.isTemplate = true
            button.image = icon
            button.target = self
            button.action = #selector(togglePopover)
            button.setAccessibilityLabel("Fommi")
        }
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(updateWindowMotion(_:)),
                           name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        center.addObserver(self, selector: #selector(dismissPopover(_:)),
                           name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        for event in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification,
                      NSWorkspace.sessionDidResignActiveNotification] {
            center.addObserver(self, selector: #selector(suspendSessions(_:)), name: event, object: nil)
        }
        // This extra lock signal can only revoke a session, never authenticate a user.
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(suspendSessions(_:)),
            name: SharingInterruption.screenLocked, object: nil, suspensionBehavior: .deliverImmediately)
        NotificationCenter.default.addObserver(self, selector: #selector(releaseInput),
                                               name: NSMenu.didBeginTrackingNotification, object: nil)
        mount()
        window.makeKeyAndOrderFront(nil)
    }

    static func restartForInput(_ model: Workspace) async -> Bool {
        guard model.canRestartForInput, let url = MacPermissions.applicationURL else { return false }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.arguments = ["--recheck-input"]
        configuration.createsNewApplicationInstance = true
        configuration.activates = NSApp.isActive
        configuration.promptsUserIfNeeded = false
        guard let next = try? await NSWorkspace.shared.openApplication(at: url, configuration: configuration),
              next.processIdentifier != ProcessInfo.processInfo.processIdentifier, !next.isTerminated else { return false }
        guard model.canRestartForInput else {
            next.terminate()
            return false
        }
        NSApp.terminate(nil)
        return true
    }

    @objc private func updateWindowMotion(_ notification: Notification? = nil) {
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        window.animationBehavior = reduced ? .none : .documentWindow
        popover?.animates = !reduced
    }

    func applyFrost(_ enabled: Bool) {
        window.isOpaque = !enabled
        window.backgroundColor = enabled ? .clear : .windowBackgroundColor
    }

    func applyAppearance(_ mode: AppearanceMode) {
        switch mode {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }

    func updateLanguage() {
        Translations.shared.language = model.language
        installMenu()
        window.title = model.demo ? "Fommi · " + L("Demo") : "Fommi"
        demoItem.title = model.demo ? L("Exit Demo") : L("Open Demo")
        indicatorGeneration = UUID()
        updateIndicator()
    }

    private func mount() {
        if model.demo { updates.stop() } else { updates.start() }
        model.refreshDisplays()
        updateLanguage()
        let view = NSHostingView(rootView: MacRoot(model: model, app: self).modifier(FommiColors(model: model)))
        view.sizingOptions = []
        window.contentView = view
        model.recheck()
        accountMonitor?.cancel()
        if let model, !model.demo {
            accountMonitor = Task {
                var previous: String?
                for await binding in Observations({ model.accountListenerBinding }) {
                    guard !Task.isCancelled else { return }
                    guard previous != binding else { continue }
                    if previous != nil, binding != nil { model.service?.stopAccountAccess() }
                    previous = binding
                    model.updateAccountSharing()
                }
            }
        }
    }

    private func updateIndicator() {
        let generation = indicatorGeneration
        withObservationTracking {
            let prompt = model.incoming != nil ? L("Screen sharing request") :
                model.host.guests.first?.audio?.allowed == false ? L("Share system audio") :
                model.guestFiles?.phase == .incoming ? L("Incoming file") : nil
            let count = model.host.guests.count
            item.button?.title = prompt != nil ? " !" : count > 0 ? " • \(count)" : ""
            item.button?.toolTip = prompt ?? (count > 0 ? model.sharingStatus : window.title)
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, self.indicatorGeneration == generation else { return }
                self.updateIndicator()
            }
        }
    }

    private func installMenu() {
        let main = NSMenu()
        func menu(_ title: String) -> NSMenu {
            let submenu = NSMenu(title: title)
            let parent = main.addItem(withTitle: title, action: nil, keyEquivalent: "")
            parent.submenu = submenu
            return submenu
        }
        let app = menu("Fommi")
        app.addItem(withTitle: L("Settings") + "…", action: #selector(settings), keyEquivalent: ",")
        demoItem = app.addItem(withTitle: L("Open Demo"), action: #selector(toggleDemo), keyEquivalent: "d")
        demoItem.keyEquivalentModifierMask = [.command, .shift]
        app.addItem(.separator())
        app.addItem(withTitle: L("Hide Fommi"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: L("Quit Fommi"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let edit = menu(L("Edit"))
        for (title, action, key) in [(L("Undo"), "undo:", "z"), (L("Cut"), "cut:", "x"),
                                     (L("Copy"), "copy:", "c"), (L("Paste"), "paste:", "v"),
                                     (L("Select all"), "selectAll:", "a")] {
            edit.addItem(withTitle: title, action: Selector(action), keyEquivalent: key)
        }
        let windows = menu(L("Window"))
        windows.addItem(withTitle: L("Open Fommi"), action: #selector(reopen), keyEquivalent: "0")
        windows.addItem(withTitle: L("Minimize"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windows.addItem(withTitle: L("Close"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        let full = windows.addItem(withTitle: L("Full screen"), action: #selector(fullScreen), keyEquivalent: "f")
        full.keyEquivalentModifierMask = [.control, .command]
        NSApp.mainMenu = main
        NSApp.windowsMenu = windows
    }

    @objc func toggleDemo() {
        guard !updates.installing else { return }
        guard window.attachedSheet == nil else { return }
        if model.demo {
            if model.needsQuitConfirmation && !confirmEnd(exitingDemo: true) { return }
            model.shutdown()
            model = standard
        } else {
            guard model.canToggleDemo, !model.startingHost else { return }
            model = Workspace(demoAt: .now, appearance: model.appearance, language: model.language,
                              colorTheme: model.colorTheme, frostedBackground: model.frostedBackground)
        }
        dismissPopover()
        mount()
        if !window.isVisible || window.isMiniaturized { showWindow() }
    }

    @objc func fullScreen() { window.toggleFullScreen(nil) }

    @objc private func settings() {
        guard window.attachedSheet == nil else { return }
        model.setup = nil
        model.navigate(.settings)
        showWindow()
    }

    @objc private func reopen() {
        if model.session.established { model.openSession() }
        showWindow()
    }

    func showWindow() {
        let fromStatusItem = popover?.isShown == true && !previewFromWindow
        dismissPopover()
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        model.windowPresented = true
        if fromStatusItem { NSApp.activate() }
    }

    @objc func togglePopover() {
        guard let button = item.button else { return }
        presentPanel(in: button, anchor: button.bounds, edge: .minY)
    }

    func previewMenu(at button: CGRect) {
        guard model.demo, let view = window.contentView, !button.isEmpty else { return }
        var anchor = button
        if !view.isFlipped { anchor.origin.y = view.bounds.height - button.maxY }
        let inHeader = model.canvas || model.setup != nil
        presentPanel(in: view, anchor: anchor, edge: inHeader ? (view.isFlipped ? .maxY : .minY) : .maxX)
    }

    nonisolated static func popoverBehavior(_ original: NSWindow.CollectionBehavior,
                                             preview: Bool) -> NSWindow.CollectionBehavior {
        // An inactive app's popover can inherit the main window's Space.
        preview ? original : original.subtracting(.moveToActiveSpace).union(.canJoinAllSpaces)
    }

    private func presentPanel(in view: NSView, anchor: NSRect, edge: NSRectEdge) {
        if popover?.isShown == true { dismissPopover(); return }
        // A Demo preview belongs to its window. A status click belongs to the menu bar.
        let popover = NSPopover()
        popover.behavior = .transient
        popover.hasFullSizeContent = true
        popover.delegate = self
        self.popover = popover
        previewFromWindow = view === window.contentView
        let host = NSHostingController(rootView: QuickPanel(model: model, app: self)
            .modifier(FommiColors(model: model))
            .environment(\.locale, model.language.locale))
        host.sizingOptions = [.preferredContentSize]
        popover.contentViewController = host
        popover.animates = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        popover.show(relativeTo: anchor, of: view, preferredEdge: edge)
        guard popover.isShown else { self.popover = nil; return }
        if let panel = host.view.window {
            panel.collectionBehavior = Self.popoverBehavior(panel.collectionBehavior, preview: previewFromWindow)
        }
    }

    @objc private func dismissPopover(_ notification: Notification? = nil) { popover?.performClose(nil) }

    func popoverWillShow(_ notification: Notification) { model.session.showPreview(true) }
    func popoverWillClose(_ notification: Notification) { model.session.showPreview(false) }
    func popoverDidClose(_ notification: Notification) {
        if notification.object as? NSPopover === popover { popover = nil }
    }

    @objc private func suspendSessions(_ notification: Notification) {
        model.suspendSessions(for: notification.name)
    }

    @objc private func releaseInput() { model.session.blur() }

    func windowDidResignKey(_ notification: Notification) { model.session.blur() }
    private func concealWindow() {
        model.hideCode()
        model.windowPresented = false
        model.tailnet.clear()
    }

    func windowWillClose(_ notification: Notification) { concealWindow(); model.session.blur() }
    func windowWillMiniaturize(_ notification: Notification) { concealWindow() }
    func windowDidDeminiaturize(_ notification: Notification) { model.windowPresented = !NSApp.isHidden }
    func applicationWillHide(_ notification: Notification) { concealWindow() }
    func applicationDidUnhide(_ notification: Notification) {
        model.windowPresented = window.isVisible && !window.isMiniaturized
    }
    func applicationDidResignActive(_ notification: Notification) { model?.session.blur() }
    func applicationDidBecomeActive(_ notification: Notification) { model?.recheck() }
    func applicationDidChangeScreenParameters(_ notification: Notification) {
        model?.refreshDisplays()
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        reopen()
        return true
    }

    private func confirmEnd(exitingDemo: Bool) -> Bool {
        let alert = NSAlert()
        alert.messageText = exitingDemo ? L("Exit Demo?") : L("Quit Fommi?")
        alert.informativeText = L("This ends the outgoing connection and all incoming control sessions, including any demos.")
        alert.addButton(withTitle: L("Cancel"))
        alert.addButton(withTitle: exitingDemo ? L("Exit Demo") : L("Quit Fommi"))
        return alert.runModal() == .alertSecondButtonReturn
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !updates.installing else { return .terminateCancel }
        dismissPopover()
        if model.needsQuitConfirmation && !confirmEnd(exitingDemo: false) { return .terminateCancel }
        accountMonitor?.cancel()
        updates.stop()
        model.shutdown()
        return .terminateNow
    }
}

private struct MenuBarMark: View {
    var body: some View {
        Canvas { context, _ in
            let arrow = Path { path in
                path.move(to: .init(x: 1, y: 3))
                path.addQuadCurve(to: .init(x: 4, y: 1.4), control: .init(x: 0.6, y: -0.4))
                path.addLine(to: .init(x: 16, y: 8))
                path.addQuadCurve(to: .init(x: 15.4, y: 10.9), control: .init(x: 19, y: 10))
                path.addLine(to: .init(x: 9.9, y: 11.8))
                path.addLine(to: .init(x: 5.1, y: 16.2))
                path.addQuadCurve(to: .init(x: 2.6, y: 15.2), control: .init(x: 2.9, y: 18))
                path.closeSubpath()
            }
            context.fill(arrow, with: .color(.black))
            context.blendMode = .destinationOut
            for x: CGFloat in [5, 10] {
                context.fill(Path(ellipseIn: CGRect(x: x - 1, y: 6, width: 2, height: 2.5)), with: .color(.black))
            }
            let smile = Path { path in
                path.move(to: .init(x: 6.1, y: 9.5))
                path.addQuadCurve(to: .init(x: 8.9, y: 9.5), control: .init(x: 7.5, y: 11.3))
            }
            context.stroke(smile, with: .color(.black), style: .init(lineWidth: 1, lineCap: .round))
        }.frame(width: 18, height: 18)
    }
}
