import AppKit
import CoreGraphics
import IOKit.hidsystem
import ScreenCaptureKit

/// The listener and every grant it issues share one immutable display snapshot.
@MainActor
final class MacDesktop: HostDesktop {
    private let display: HostDisplay
    init(display: HostDisplay) { self.display = display }

    // Existing device grants cover only the main display.
    var supportsTrust: Bool { display.isMain }
    private var scope: HostDisplay?
    private var filter: SCContentFilter?
    private struct Capture {
        let settings: Picture
        let config: SCStreamConfiguration
        let feed: ScreenFeed
        let stream: SCStream
        let video: Packet.Video
        let encoder: VideoEncoder?
        let refinement = ScreenRefinement()
    }
    private var current: Capture?
    private var audio: (stream: SCStream, feed: SystemAudioFeed)?

    func startAudio() throws -> AsyncStream<Data> {
        guard audio == nil, scope != nil, let filter, screenAllowed else { throw Problem.capture }
        let feed = SystemAudioFeed()
        let stream = SCStream(filter: filter, configuration: SystemAudioFeed.configuration(), delegate: feed)
        try stream.addStreamOutput(feed, type: .audio, sampleHandlerQueue:
            DispatchQueue(label: "dev.terrytan.Fommi.audio", qos: .userInitiated))
        audio = (stream, feed)
        Task { [weak self] in
            guard self?.audio?.feed === feed else { return }
            do {
                try await stream.startCapture()
                // Revocation can race the asynchronous start.
                if self?.audio?.feed !== feed { try? await stream.stopCapture() }
            } catch { feed.packets.continuation.finish() }
        }
        return feed.packets.stream
    }

    func stopAudio() {
        audio?.feed.packets.continuation.finish()
        audio?.stream.stopCapture { _ in }
        audio = nil
    }

    func restartVideo() {
        // Keep the active capture so a lost datagram does not change display scope.
        resetEncoder = true
    }
    private var resetEncoder = false
    private var budget: Int?
    private var quality: StreamQuality?
    private var hasBase = false
    func tune(_ percent: Int?, quality: StreamQuality?) {
        self.quality = quality
        budget = percent.map { quality?.budget($0) ?? $0 }
    }
    var cursorPosition: CursorPosition? {
        guard let scope, let point = CGEvent(source: nil)?.location else { return nil }
        return scope.cursor(at: point)
    }
    private var pointer = MacInput()
    private var controls = WindowControls()
    private var generation = UUID()

    var screenAllowed: Bool {
        current?.feed.active != false && CGPreflightScreenCaptureAccess() && display.isCurrent
    }
    var inputAllowed: Bool { CGPreflightPostEventAccess() }
    var choices: PictureCapabilities { .jpeg }

    func begin() {
        scope = display
        generation = UUID()
    }

    func updateControls(_ options: DesktopOptions) -> Bool? {
        guard let scope, screenAllowed, inputAllowed else { return nil }
        return controls.apply(options, display: scope)
    }

    func capture(_ settings: Picture, video: Packet.Video?) async throws -> EncodedFrame {
        // The live OS stream supplies new pixels. Never start another capture
        // without preflight. HostService also checks the grant before publication.
        guard let scope, scope.isCurrent, current?.feed.active != false, !Task.isCancelled else { throw Problem.capture }
        let token = generation
        if filter == nil {
            guard screenAllowed else { throw Problem.capture }
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard token == generation,
                  let display = content.displays.first(where: { scope.matches(id: $0.displayID, frame: $0.frame) }),
                  screenAllowed, !Task.isCancelled else { throw Problem.capture }
            filter = SCContentFilter(display: display, excludingWindows: [])
        }
        guard let filter else { throw Problem.capture }
        let codec = video ?? .jpeg
        if current?.settings != settings || current?.video != codec {
            if let old = current {
                current = nil
                old.feed.close()
                try await old.stream.stopCapture()
            }
            guard token == generation, screenAllowed, !Task.isCancelled else { throw Problem.capture }
            hasBase = false
            let output = settings.resolution.fitted(scope.captureSize)
            let config = SCStreamConfiguration()
            // 4:2:0 chroma subsampling needs even pixel dimensions.
            let width = Int(output.width), height = Int(output.height)
            config.width = codec != .jpeg && width > 1 ? width - width % 2 : width
            config.height = codec != .jpeg && height > 1 ? height - height % 2 : height
            config.minimumFrameInterval = CMTime(value: 1, timescale: Int32(settings.rate.rawValue))
            config.queueDepth = 3
            config.showsCursor = budget == nil
            config.capturesAudio = false
            config.captureMicrophone = false
            config.pixelFormat = kCVPixelFormatType_32BGRA
            // Raw refinement strips and the video encoder must see the same RGB primaries.
            config.colorSpaceName = CGColorSpace.sRGB
            let feed = ScreenFeed()
            let stream = SCStream(filter: filter, configuration: config, delegate: feed)
            try stream.addStreamOutput(feed, type: .screen, sampleHandlerQueue:
                DispatchQueue(label: "dev.terrytan.Fommi.screen", qos: .userInteractive))
            let encoder = codec == .jpeg ? nil : VideoEncoder(rate: settings.rate)
            if let encoder {
                Task { [width = config.width, height = config.height] in
                    await encoder.prepare(width: width, height: height, preferred: codec)
                }
            }
            current = Capture(settings: settings, config: config, feed: feed, stream: stream, video: codec, encoder: encoder)
            try await stream.startCapture()
            guard token == generation, current?.feed === feed, screenAllowed, !Task.isCancelled else {
                feed.close()
                try? await stream.stopCapture()
                throw Problem.capture
            }
        }
        guard let current else { throw Problem.capture }
        let frame: ScreenFrame
        let idle: Bool
        if let live = try await current.feed.next() {
            idle = false
            frame = live
        } else {
            guard token == generation, screenAllowed, !Task.isCancelled else { throw Problem.capture }
            idle = true
            frame = try await withCheckedThrowingContinuation { result in
                SCScreenshotManager.captureSampleBuffer(contentFilter: filter, configuration: current.config) { sample, error in
                    guard error == nil else {
                        result.resume(throwing: Problem.capture)
                        return
                    }
                    guard let pixels = sample?.imageBuffer else {
                        result.resume(throwing: MissingScreenSample())
                        return
                    }
                    result.resume(returning: ScreenFrame(pixels: pixels, received: .now))
                }
            }
        }
        guard token == generation, scope.isCurrent, current.feed.active, !Task.isCancelled,
              CVPixelBufferGetWidth(frame.pixels) == current.config.width,
              CVPixelBufferGetHeight(frame.pixels) == current.config.height else { throw Problem.capture }
        let forceKey = resetEncoder
        resetEncoder = false
        if forceKey { hasBase = false }
        let start = ContinuousClock.now
        let patch: EncodedFrame?
        if let quality, quality != .responsive, current.encoder != nil {
            patch = await current.refinement.update(frame, enabled: hasBase, idle: idle && quality != .economy)
        } else { patch = nil }
        var result: EncodedFrame
        if let patch {
            result = patch
        } else {
            result = try await frame.encode(using: current.encoder, percent: budget ?? 100, forceKey: forceKey)
        }
        guard token == generation, current.feed.active, !Task.isCancelled else { throw Problem.capture }
        hasBase = (result.parameters != nil || result.patch != nil) && quality != .responsive && quality != nil
        result.encodeMS = (ContinuousClock.now - start).streamMS
        return result
    }

    func writeClipboard(_ text: String) -> Bool {
        guard scope != nil, inputAllowed, screenAllowed else { return false }
        let board = NSPasteboard.general
        board.prepareForNewContents(with: .currentHostOnly)
        return board.setString(text, forType: .string)
    }

    func readClipboard() -> Data? {
        guard scope != nil, inputAllowed, screenAllowed else { return nil }
        let board = NSPasteboard.general
        let count = board.changeCount
        guard let items = board.pasteboardItems, let bytes = Self.clipboardText(items),
              count == board.changeCount else { return nil }
        return bytes
    }

    static func clipboardText(_ items: [NSPasteboardItem]) -> Data? {
        guard items.count == 1, let item = items.first, item.types.contains(.string),
              !item.types.contains(.fileURL),
              !item.types.contains(.init("org.nspasteboard.ConcealedType")),
              !item.types.contains(.init("org.nspasteboard.TransientType")) else { return nil }
        return item.data(forType: .string)
    }

    func inject(_ event: RemoteInput) {
        guard let scope, inputAllowed, screenAllowed else { release(); return }
        if (event.kind == .keyDown || event.kind == .text), NSScreen.screens.count > 1 {
            guard controls.focusedWindow(in: scope.bounds) != nil, scope.isCurrent else { return }
        }
        pointer.post(event, display: scope)
    }

    func release() { if let scope { pointer.release(in: scope) } }

    func finish() {
        stopAudio()
        release()
        generation = UUID()
        current?.feed.close()
        current?.stream.stopCapture { _ in }
        current = nil
        filter = nil
        budget = nil
        quality = nil
        resetEncoder = false
        hasBase = false
        controls = WindowControls()
        scope = nil
    }
}

// USB HID usage to Mac virtual key. Layout-specific printable text is sent as Unicode.
enum MacKey {
    private static let codes: [CGKeyCode] = [
        0, 11, 8, 2, 14, 3, 5, 4, 34, 38, 40, 37, 46, 45, 31, 35, 12, 15, 1, 17, 32, 9, 13, 7, 16, 6,
        18, 19, 20, 21, 23, 22, 26, 28, 25, 29,
        36, 53, 51, 48, 49, 27, 24, 33, 30, 42, 10, 41, 39, 50, 43, 47, 44, 57,
        122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111,
        105, 107, 113, 114, 115, 116, 117, 119, 121, 124, 123, 125, 126
    ]
    static let modifiers: [CGKeyCode] = [59, 56, 58, 55, 62, 60, 61, 54]
    private static let flags: [CGEventFlags] = [.maskControl, .maskShift, .maskAlternate, .maskCommand]
    private static let sides = [
        NX_DEVICELCTLKEYMASK, NX_DEVICELSHIFTKEYMASK, NX_DEVICELALTKEYMASK, NX_DEVICELCMDKEYMASK,
        NX_DEVICERCTLKEYMASK, NX_DEVICERSHIFTKEYMASK, NX_DEVICERALTKEYMASK, NX_DEVICERCMDKEYMASK
    ]

    static func configure(_ event: CGEvent, for input: RemoteInput, keys: Set<Int>) {
        if input.kind == .keyDown || input.kind == .keyUp, let code = input.code, (224...231).contains(code) {
            event.type = .flagsChanged
        }
        // Rebuild from held remote keys only, preserving the side for modifier-only shortcuts.
        var modifiers = CGEventFlags()
        for code in keys where (224...231).contains(code) {
            modifiers.insert(flags[(code - 224) % 4])
            modifiers.insert(CGEventFlags(rawValue: UInt64(sides[code - 224])))
        }
        event.flags = modifiers
    }

    static func virtual(_ usage: Int) -> CGKeyCode? {
        if (224...231).contains(usage) { return modifiers[usage - 224] }
        if (4...82).contains(usage) { return codes[usage - 4] }
        return nil
    }

    static func usage(_ code: CGKeyCode) -> Int? {
        if let index = modifiers.firstIndex(of: code) { return index + 224 }
        return codes.firstIndex(of: code).map { $0 + 4 }
    }
}

private struct MacInput {
    private var held = HeldInput()
    private let source = CGEventSource(stateID: .privateState)

    mutating func release(in display: HostDisplay) {
        for event in held.releases() { emit(event, in: display) }
    }

    mutating func post(_ event: RemoteInput, display: HostDisplay) {
        guard held.accept(event) else { return }
        emit(event, in: display)
    }

    private func emit(_ input: RemoteInput, in display: HostDisplay) {
        let event: CGEvent?
        switch input.kind {
        case .down, .up, .move:
            guard let x = input.x, let y = input.y else { return }
            // A disconnected display's old coordinates may now belong to a different screen.
            let location: CGPoint
            if input.kind == .up && !display.isCurrent {
                guard let point = CGEvent(source: nil)?.location else { return }
                location = point
            } else { location = display.point(x: x, y: y) }
            let right = input.code == 1 || (input.kind == .move && held.buttons.contains(1))
            let type: CGEventType
            if input.kind == .down { type = right ? .rightMouseDown : .leftMouseDown }
            else if input.kind == .up { type = right ? .rightMouseUp : .leftMouseUp }
            else if held.buttons.isEmpty { type = .mouseMoved }
            else { type = right ? .rightMouseDragged : .leftMouseDragged }
            event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: location,
                            mouseButton: right ? .right : .left)
        case .wheel:
            let point: CGPoint
            if let x = input.x, let y = input.y {
                point = display.point(x: x, y: y)
            } else {
                guard let cursor = CGEvent(source: nil)?.location else { return }
                point = cursor
            }
            guard display.bounds.contains(point) else { return }
            event = CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 1,
                            wheel1: Int32(input.code ?? 0), wheel2: 0, wheel3: 0)
            event?.location = point
        case .keyDown, .keyUp:
            guard let usage = input.code, let key = MacKey.virtual(usage) else { return }
            event = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: input.kind == .keyDown)
        case .text:
            guard let text = input.text else { return }
            for scalar in text.unicodeScalars {
                let units = Array(scalar.utf16)
                for down in [true, false] {
                    let key = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down)
                    key?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                    key?.flags = []
                    key?.post(tap: .cghidEventTap)
                }
            }
            return
        case .release: return
        }
        guard let event else { return }
        MacKey.configure(event, for: input, keys: held.keys)
        event.post(tap: .cghidEventTap)
    }
}

// A still request completed without an error but supplied no pixels.
struct MissingScreenSample: Error {}
