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

@Test func relayRecoveryLimitsRetriesAndSkipsLateFragments() throws {
    let start = ContinuousClock.now
    var state = RelayRecovery()
    let isolated = state.lost(laneReady: true, now: start)
    #expect(isolated)
    for (time, delay) in [(1, 3), (5, 8)] {
        let now = start + .seconds(time)
        let keep = state.lost(laneReady: true, now: now)
        #expect(!keep)
        let early = state.resume(now: now + .seconds(delay - 1))
        let ready = state.resume(now: now + .seconds(delay))
        #expect(!early && ready)
    }
    let closed = state.lost(laneReady: false, now: start + .seconds(14))
    #expect(!closed && state.exhausted && state.retryAt == nil && state.retries == 2)

    var buffer = BurstBuffer()
    let bytes = Data(repeating: 9, count: 1500)
    let next = BurstHeader(id: 2, bytes: bytes.count)
    next.fragments(bytes).forEach { buffer.insert($0) }
    buffer.discard(through: 1)
    BurstHeader(id: 1, bytes: bytes.count).fragments(bytes).forEach { buffer.insert($0) }
    let frame = buffer.take(next)
    #expect(frame == bytes)
    for limit in [7, 33] {
        #expect(throws: Problem.incompatible) {
            try Packet(type: .pull, budget: 100, datagrams: true, burstLimit: limit).encode()
        }
    }
    #expect(throws: Problem.incompatible) { try Packet(type: .relayOpen, ticket: Data(count: 32), burstLimit: 16).encode() }
    #expect(throws: Problem.incompatible) { try Packet(type: .pull, budget: 100, burstLimit: 16).encode() }
}

@Test func adaptiveVideoTracksActualDeliveryAndRespectsManualLimits() throws {
    var policy = StreamPolicy()
    policy.echo(4)
    #expect(policy.burstLimit == 32)
    let start = ContinuousClock.now
    _ = policy.record(bytes: 1, encodeMS: nil, decodeMS: 1, now: start)
    policy.presented(12)
    policy.presented(.nan)
    _ = policy.record(bytes: 500, encodeMS: 4, decodeMS: 2, datagram: true, now: start + .milliseconds(100))
    let window = policy.record(bytes: 1000, encodeMS: 4, decodeMS: 2, now: start + .seconds(1))
    let report = try #require(window)
    #expect(report.decodedFPS == 2 && report.shownFPS == 1 && report.presentMS == 12 && report.quicPercent == 50)
    for _ in 0..<4 { policy.observe(fps: 60, target: 60, continuous: true) }
    #expect(policy.depth == 1)
    policy.echo(44)
    #expect(policy.burstLimit == 16)
    policy.lost()
    #expect(policy.percent == 80 && policy.lostFrames == 1)
    for _ in 0..<16 { policy.observe(fps: 15, target: 60, continuous: true) }
    let sixty = Picture(resolution: .fullHD, rate: .sixty)
    #expect(policy.target(sixty, automatic: true, choices: .jpeg).rate == .thirty)
    #expect(policy.target(sixty, automatic: false, choices: .jpeg) == sixty)
    #expect(policy.target(sixty, automatic: true, choices: .init(pairs: [sixty])) == sixty)
    for _ in 0..<40 { policy.observe(fps: 60, target: 60, continuous: true) }
    #expect(policy.autoRate == .sixty)
    let preference = Picture(resolution: .fullHD, rate: .auto)
    var state = PictureState(target: preference, capabilities: .jpeg)
    let pending = state.request(preference)
    state.resolve(try #require(pending), applied: sixty)
    state.updateAutomatic(Picture(resolution: .fullHD, rate: .fortyFive))
    state.updateAutomatic(Picture(resolution: .hd, rate: .thirty))
    #expect(state.requested == preference && state.applied?.rate == .fortyFive && state.applied?.resolution == .fullHD)
}
