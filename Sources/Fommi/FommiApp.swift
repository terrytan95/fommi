import AppKit
import SwiftUI

@main @MainActor
final class FommiApp: NSObject, NSApplicationDelegate, NSWindowDelegate, NSPopoverDelegate {
    private var window: NSWindow!
    private var item: NSStatusItem!
    private let popover = NSPopover()
    private var previewFromWindow = false
    private lazy var standard = Workspace()
    private var model: Workspace!
    private var demoItem: NSMenuItem!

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
        NSWindow.allowsAutomaticWindowTabbing = false
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1060, height: 730),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                          backing: .buffered, defer: false)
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
            let renderer = ImageRenderer(content: Mascot(size: 18, style: .template))
            renderer.scale = 2
            let icon = renderer.nsImage ?? NSImage(systemSymbolName: "cursorarrow", accessibilityDescription: "Fommi")
            icon?.size = NSSize(width: 18, height: 18)
            icon?.isTemplate = true
            button.image = icon
            button.target = self
            button.action = #selector(togglePopover)
            button.setAccessibilityLabel("Fommi")
        }
        popover.behavior = .transient
        popover.delegate = self
        installMenu()
        mount()
        window.makeKeyAndOrderFront(nil)
    }

    private func mount() {
        window.title = model.demo ? "Fommi · " + L("Demo") : "Fommi"
        item.button?.toolTip = window.title
        demoItem.title = model.demo ? L("Exit Demo") : L("Open Demo")
        let view = NSHostingView(rootView: MacRoot(model: model, app: self))
        view.sizingOptions = []
        window.contentView = view
        model.recheck()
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
        guard window.attachedSheet == nil else { return }
        if model.demo {
            if model.needsQuitConfirmation && !confirmEnd(exitingDemo: true) { return }
            model.shutdown()
            model = standard
        } else {
            guard !model.needsQuitConfirmation else { return }
            model = Workspace(demoAt: .now)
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
        let fromStatusItem = popover.isShown && !previewFromWindow
        dismissPopover()
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        if fromStatusItem { NSApp.activate() }
    }

    @objc func togglePopover() {
        if popover.isShown { dismissPopover(); return }
        guard let button = item.button else { return }
        presentPanel(in: button, anchor: button.bounds, edge: .minY)
    }

    func previewMenu() {
        if popover.isShown { dismissPopover(); return }
        guard model.demo, let view = window.contentView else { return }
        let y = view.isFlipped ? 40.0 : view.bounds.height - 40
        presentPanel(in: view, anchor: NSRect(x: view.bounds.width - 192, y: y, width: 1, height: 1),
                     edge: view.isFlipped ? .maxY : .minY)
    }

    private func presentPanel(in view: NSView, anchor: NSRect, edge: NSRectEdge) {
        previewFromWindow = view === window.contentView
        let host = NSHostingController(rootView: QuickPanel(model: model, app: self))
        host.sizingOptions = [.preferredContentSize]
        popover.contentViewController = host
        popover.animates = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        popover.show(relativeTo: anchor, of: view, preferredEdge: edge)
    }

    func dismissPopover() {
        if popover.isShown { popover.performClose(nil) }
    }

    func popoverWillShow(_ notification: Notification) { model.session.showPreview(true) }
    func popoverWillClose(_ notification: Notification) { model.session.showPreview(false) }
    func popoverDidClose(_ notification: Notification) { popover.contentViewController = nil }

    func windowDidResignKey(_ notification: Notification) { model.session.blur() }
    func windowWillClose(_ notification: Notification) { model.session.blur() }
    func applicationDidResignActive(_ notification: Notification) { model?.session.blur() }
    func applicationDidBecomeActive(_ notification: Notification) { model?.recheck() }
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
        dismissPopover()
        if model.needsQuitConfirmation && !confirmEnd(exitingDemo: false) { return .terminateCancel }
        model.shutdown()
        return .terminateNow
    }
}
