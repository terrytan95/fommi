import AppKit

/// A local snapshot. No display identifier is saved or accepted from a controller.
struct HostDisplay: Identifiable, Hashable {
    let id: CGDirectDisplayID
    let name: String
    let isMain: Bool
    let bounds: CGRect
    let pixels: CGSize
    let rotation: Double
    let modeID: Int32
    let serial: UInt32

    fileprivate static func read(_ id: CGDirectDisplayID, name: String) -> Self? {
        guard id != kCGNullDirectDisplay, CGDisplayIsActive(id) != 0, CGDisplayIsInMirrorSet(id) == 0,
              let mode = CGDisplayCopyDisplayMode(id) else { return nil }
        let bounds = CGDisplayBounds(id)
        guard !bounds.isEmpty, mode.pixelWidth > 0, mode.pixelHeight > 0 else { return nil }
        let pixels = CGSize(width: mode.pixelWidth, height: mode.pixelHeight)
        return Self(id: id, name: name, isMain: id == CGMainDisplayID(), bounds: bounds,
                    pixels: pixels, rotation: CGDisplayRotation(id), modeID: mode.ioDisplayModeID,
                    serial: CGDisplaySerialNumber(id))
    }

    var isCurrent: Bool { self == Self.read(id, name: name) }

    func matches(id: CGDirectDisplayID, frame: CGRect) -> Bool {
        self.id == id && bounds == frame
    }

    var captureSize: CGSize {
        // Some rotated modes report panel pixels in the original orientation.
        if (bounds.width < bounds.height) != (pixels.width < pixels.height) {
            return CGSize(width: pixels.height, height: pixels.width)
        }
        return pixels
    }

    var title: String {
        let size = "\(Int(bounds.width)) × \(Int(bounds.height))"
        return [name, isMain ? L("Main display") : nil, size].compactMap { $0 }.joined(separator: " · ")
    }

    func point(x: Double, y: Double) -> CGPoint {
        CGPoint(x: bounds.minX + x * (bounds.width - 1),
                y: bounds.minY + y * (bounds.height - 1))
    }

    func cursor(at point: CGPoint) -> CursorPosition? {
        guard bounds.contains(point) else { return nil }
        return CursorPosition(x: min(1, (point.x - bounds.minX) / max(1, bounds.width - 1)),
                              y: min(1, (point.y - bounds.minY) / max(1, bounds.height - 1)))
    }

    func visibleArea(frame: CGRect, visible: CGRect) -> CGRect? {
        let area = CGRect(x: bounds.minX + visible.minX - frame.minX,
                          y: bounds.minY + frame.maxY - visible.maxY,
                          width: visible.width, height: visible.height)
        return frame.size == bounds.size && !area.isEmpty && bounds.contains(area) ? area : nil
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID? {
        deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
    }
}

extension Workspace {
    func refreshDisplays() {
        guard !demo else { return }
        let screens = NSScreen.screens
        let available = screens.enumerated().compactMap { index, screen -> HostDisplay? in
            guard let id = screen.displayID else { return nil }
            return HostDisplay.read(id, name: "\(index + 1) · \(screen.localizedName)")
        }
        updateDisplays(available, singleScreen: screens.count == 1)
    }
}
