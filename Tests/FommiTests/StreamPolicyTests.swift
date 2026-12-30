import Foundation
import Testing
@testable import Fommi

@Test func streamPolicyBoundsBackpressureAndRecovers() throws {
    var policy = StreamPolicy()
    policy.echo(85)
    for _ in 0..<3 { policy.observe(fps: 28, target: 60, continuous: true) }
    #expect(policy.depth == 5 && policy.percent == 100)
    for _ in 0..<12 { policy.observe(fps: 1, target: 60, continuous: false) }
    #expect(policy.percent == 100)
    for _ in 0..<30 { policy.observe(fps: 18, target: 60, continuous: true) }
    #expect(policy.percent == 35)
    policy.echo(5)
    for _ in 0..<50 { policy.observe(fps: 60, target: 60, continuous: true) }
    #expect(policy.depth == 2 && policy.percent == 100)
    let start = ContinuousClock.now
    #expect(policy.record(bytes: 4, encodeMS: nil, decodeMS: 1, now: start) == nil)
    let measured = policy.record(bytes: 750000, encodeMS: 4, decodeMS: 3, now: start + .seconds(1))
    let report = try #require(measured)
    #expect(report.mbps == 6 && report.encodeMS == 4 && report.decodeMS == 3 && report.roundTripMS == 5)
}

@Test func adaptiveStreamBoundsAndCompatibility() throws {
    #expect(throws: Problem.incompatible) { try Packet(type: .pull, budget: 0).encode() }
    #expect(throws: Problem.incompatible) { try Packet(type: .cursor, cursor: .init(x: 2, y: 0)).encode() }
    let legacy = try Packet.parse(Data(#"{"type":"pull","picture":{"resolution":"hd","rate":60}}"#.utf8))
    #expect(legacy.budget == nil && legacy.adaptive == nil)
}

@Test func datagramOrderingAndBounds() throws {
    var buffer = BurstBuffer()
    let source = Data(repeating: 7, count: 2530)
    let header = BurstHeader(id: 1, bytes: source.count)
    let parts = header.fragments(source)
    #expect(parts.count == 3)
    buffer.insert(parts[2]); buffer.insert(parts[0]); buffer.insert(parts[0])
    let incomplete = buffer.take(header)
    #expect(incomplete == nil)
    buffer.insert(parts[1])
    let result = buffer.take(header)
    #expect(result == source)
    parts.forEach { buffer.insert($0) }
    let replay = buffer.take(header)
    #expect(replay == nil)
    #expect(!BurstHeader(id: 1, bytes: BurstHeader.maximum + 1).valid)
    #expect(!BurstHeader(id: 0, bytes: 3).valid)
}

@MainActor @Test func qualityPresetPreservesPreferencesAndManualSizes() throws {
    let suite = "Fommi.tests.stream." + UUID().uuidString
    let prefs = try #require(UserDefaults(suiteName: suite))
    defer { prefs.removePersistentDomain(forName: suite) }
    let workspace = Workspace(storage: prefs)
    #expect(workspace.streamQuality == .balanced)
    workspace.streamQuality = .detail
    let demo = Workspace(demoAt: .now)
    demo.streamQuality = .economy
    #expect(Workspace(storage: prefs).streamQuality == .detail)
    let manual = Picture(resolution: .qhd, rate: .oneTwenty)
    let target = MobilePictureTarget()
    for mode in StreamQuality.allCases {
        #expect(target.request(manual, choices: .jpeg, viewport: CGSize(width: 800, height: 600),
                               aspect: 1.78, maxTier: mode.maxAutoTier) == manual)
    }
    #expect(StreamQuality.detail.budget(100) == 150)
    #expect(StreamQuality.economy.budget(100) == 50)
    #expect(target.request(Picture(), choices: .jpeg, viewport: CGSize(width: 2560, height: 1440),
                           aspect: 1.78, maxTier: StreamQuality.economy.maxAutoTier).resolution == .hd)
}
