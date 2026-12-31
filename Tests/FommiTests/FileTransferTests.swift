import Foundation
import Testing
@testable import Fommi

@Test func fileTransferCapabilityIsOfferOnly() throws {
    for invalid in [#"{"type":"hello","acceptsFiles":true}"#, #"{"type":"offer","acceptsFiles":false}"#,
                    #"{"type":"input","file":{"id":"00000000-0000-0000-0000-000000000000","action":{"cancel":{}}}}"#] {
        #expect(throws: Problem.incompatible) { try Packet.parse(Data(invalid.utf8)) }
    }
}

@Test func fileTransferWireBoundsAndLegacyOffer() throws {
    var offer = Packet.offer(.jpeg)
    #expect(try Packet.parse(Data(offer.encode().dropFirst(4))).acceptsFiles == nil)
    offer.acceptsFiles = true
    #expect(try Packet.parse(Data(offer.encode().dropFirst(4))).pictureOffer == .jpeg)
    let bytes = Data(repeating: 255, count: FileMessage.chunkSize)
    let message = FileMessage(id: UUID(), action: .chunk(offset: 0, bytes: bytes))
    let wire = try Packet(type: .file, file: message).encode()
    #expect(wire.count <= Packet.maxHeader + 4)
    let parsed = try Packet.parse(Data(wire.dropFirst(4)))
    guard case let .chunk(offset, data) = parsed.file?.action else { Issue.record("Missing chunk"); return }
    #expect(offset == 0 && data == bytes)
    let oversized = FileMessage(id: message.id, action: .chunk(offset: 0, bytes: bytes + Data([1])))
    for packet in [Packet(type: .file), Packet(type: .file, size: 1, file: message),
                   Packet(type: .file, file: oversized), Packet(type: .filesReady, input: .init(kind: .release))] {
        let json = try JSONEncoder().encode(packet)
        #expect(throws: Problem.incompatible) { try Packet.parse(json) }
    }
}

@Test func fileTransferConfinesSelectionAndNeverReplaces() async throws {
    let manager = FileManager.default
    let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
    try manager.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? manager.removeItem(at: root) }
    let destination = try await SelectedFile.Folder.openFolder(root)
    let original = root.appending(path: "原文")
    let link = root.appending(path: "link")
    let data = Data([0, 1, 255])
    try await destination.save(data, named: "原文") { true }
    await #expect(throws: SelectedFile.Failure.invalid) {
        try await destination.save(data, named: "revoked") { false }
    }
    try manager.createSymbolicLink(at: link, withDestinationURL: original)
    for name in ["原文", "link"] {
        await #expect(throws: SelectedFile.Failure.exists) { try await destination.save(Data(), named: name) { true } }
    }
    #expect(try Data(contentsOf: original) == data)
    #expect(try manager.contentsOfDirectory(atPath: root.path).sorted() == ["link", "原文"])
    for url in [root, link, URL(string: "https://example.invalid/example")!] {
        await #expect(throws: SelectedFile.Failure.invalid) { try await SelectedFile.read(url) }
    }
    let maxFile = root.appending(path: "max")
    try Data(count: SelectedFile.limit).write(to: maxFile)
    #expect(try await SelectedFile.read(maxFile).count == SelectedFile.limit)
    try Data(count: SelectedFile.limit + 1).write(to: maxFile)
    await #expect(throws: SelectedFile.Failure.tooLarge) { try await SelectedFile.read(maxFile) }
}

@MainActor @Test func fileTransferRejectsUnsolicitedDataAndStalePicker() async throws {
    var messages = [FileMessage]()
    let transfer = FileTransfer(allowed: { true }, send: { messages.append($0); return true })
    let id = UUID()
    func offer(_ name: String, _ count: Int) {
        transfer.receive(.init(id: id, action: .offer(name: name, count: count)))
    }
    for path in ["", ".", "..", ".hidden", "/tmp/x", "../x", "x/y", "x\\y", "a:b", "x\0y", "a\nb",
                 "a\u{202e}gpj.exe", " ", String(repeating: "名", count: 86)] {
        offer(path, 1)
        #expect(!transfer.busy)
    }
    offer("ok", -1)
    offer("ok", SelectedFile.limit + 1)
    #expect(!transfer.busy)
    messages = []
    offer("ok", 1)
    #expect(transfer.phase == .incoming && messages.isEmpty)
    let stale = transfer.selection
    transfer.receive(.init(id: id, action: .chunk(offset: 0, bytes: Data([0]))))
    #expect(transfer.phase == .failed && messages.count == 1)
    offer("new", 2)
    transfer.pick(.temporaryDirectory, selection: stale)
    #expect(transfer.phase == .incoming)
    transfer.pick(.temporaryDirectory, selection: transfer.selection)
    try await waitFor { transfer.phase == .receiving }
    transfer.receive(.init(id: id, action: .chunk(offset: 0, bytes: Data([0]))))
    #expect(transfer.phase == .failed)
}
