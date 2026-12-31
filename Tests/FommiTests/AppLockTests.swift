import Foundation
import Testing
@testable import Fommi

@MainActor
private final class LockFixture {
    var saved = false
    var storageError = false
    var failure: AppLock.Issue?
    var duringAuthentication: (() -> Void)?
    var duringWrite: (() -> Void)?
    var requests: [AppLock.Purpose] = []
    var writes: [Bool] = []
    lazy var lock = AppLock(read: { [unowned self] in
        if storageError { throw Problem.secureStore }
        return saved
    }, write: { [unowned self] value in
        if storageError { throw Problem.secureStore }
        writes.append(value)
        saved = value
        duringWrite?()
    }, authenticate: { [unowned self] purpose in
        requests.append(purpose)
        duringAuthentication?()
        if let failure { throw failure }
    })
}

@MainActor @Test func appLockLateSuccessCannotOutliveItsWindow() async throws {
    let device = LockFixture()
    device.saved = true
    let lock = device.lock
    device.duringAuthentication = { lock.setActive(false) }
    lock.setActive(true)
    await lock.operation?.value
    #expect(lock.isLocked)
    lock.setActive(true)
    #expect(!lock.isLocked && device.requests == [.unlock])
    device.duringAuthentication = { lock.background() }
    lock.change(to: false)
    await lock.operation?.value
    #expect(lock.isLocked && device.writes.isEmpty)
    lock.setActive(true)
    await lock.operation?.value
    #expect(lock.isLocked && lock.operation == nil)
    device.duringAuthentication = nil
    lock.setActive(true)
    await lock.operation?.value
    #expect(!lock.isLocked && device.requests == [.unlock, .change(false), .unlock, .unlock])
}

@MainActor @Test func appLockRechecksAnInterruptedKeychainWrite() async {
    let device = LockFixture()
    let lock = device.lock
    lock.setActive(true)
    await lock.operation?.value
    device.duringWrite = { lock.background() }
    lock.change(to: true)
    await lock.operation?.value
    #expect(device.saved && lock.enabled == nil && lock.isLocked && lock.protectsPrivacy)
    device.failure = .cancelled
    lock.setActive(true)
    await lock.operation?.value
    #expect(lock.enabled == true && lock.isLocked && device.requests == [.change(true), .unlock])
}

@MainActor @Test func appLockChangesRequireFreshAuthenticationAndDurableStorage() async throws {
    let device = LockFixture()
    let lock = device.lock
    #expect(lock.isLocked && lock.protectsPrivacy)
    lock.setActive(true)
    await lock.operation?.value
    #expect(!lock.isLocked && !lock.protectsPrivacy && device.requests.isEmpty)
    device.failure = .cancelled
    lock.change(to: true)
    await lock.operation?.value
    #expect(lock.enabled == false && device.writes.isEmpty)
    device.failure = nil
    lock.change(to: true)
    lock.change(to: true)
    await lock.operation?.value
    #expect(lock.enabled == true && !lock.isLocked && lock.protectsPrivacy)
    device.storageError = true
    lock.change(to: false)
    await lock.operation?.value
    #expect(lock.issue == .storage && lock.enabled == true && device.saved)
    device.storageError = false
    device.failure = .failed
    lock.change(to: false)
    await lock.operation?.value
    #expect(device.writes == [true])
    device.failure = nil
    lock.change(to: false)
    await lock.operation?.value
    lock.background()
    #expect(!lock.isLocked && device.writes == [true, false])
    #expect(device.requests == [.change(true), .change(true), .change(false), .change(false), .change(false)])
}

@MainActor @Test func appLockReadFailureAndDeniedAuthenticationStayClosedUntilRetry() async throws {
    let device = LockFixture()
    device.saved = true
    device.storageError = true
    let lock = device.lock
    lock.setActive(true)
    await lock.operation?.value
    #expect(lock.issue == .storage && lock.isLocked && lock.protectsPrivacy && device.requests.isEmpty)
    device.storageError = false
    for failure in [AppLock.Issue.cancelled, .failed, .unavailable] {
        device.failure = failure
        lock.unlock()
        await lock.operation?.value
        lock.setActive(false)
        lock.setActive(true)
        lock.change(to: false)
        #expect(lock.operation == nil && lock.isLocked && lock.issue == failure)
    }
    device.failure = nil
    lock.unlock()
    await lock.operation?.value
    #expect(!lock.isLocked && lock.issue == nil && device.requests == Array(repeating: .unlock, count: 4))
    #expect(device.writes.isEmpty)
}

@MainActor @Test func appLockGatesWindowsDevicesAndDemo() async throws {
    let device = LockFixture()
    device.saved = true
    device.failure = .cancelled
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let model = Workspace(storage: defaults)
    let computer = Computer(name: "Test", addresses: ["test.invalid"], kind: .desktop)
    model.saveComputer(computer)
    let store = ControllerStore(model: model, appLock: device.lock)
    let first = UUID(), second = UUID()
    store.update(first, phase: .active)
    store.update(second, phase: .active)
    await device.lock.operation?.value
    #expect(!store.canOpenDevice(in: first) && !store.canOpenDevice(in: second))
    model.connect(computer.id)
    #expect(model.session.target == nil && model.viewer == nil && !model.canCheck(computer))
    #expect(!model.canToggleDemo)
    await #expect(throws: Problem.busy) { try await model.pair("invalid") }
    await #expect(throws: Problem.busy) { try await model.pairUsingAccount() }
    model.panel = .computer(nil)
    await #expect(throws: Problem.busy) { try await model.joinWithCode("123456", address: "test.invalid") }
    let receiver = CableReceiver()
    await receiver.start(model)
    #expect(receiver.issue == .busy && receiver.port == nil)
    model.navigate(.tailscale)
    #expect(!model.canUseDirectory)
    device.failure = nil
    device.lock.unlock()
    await device.lock.operation?.value
    #expect(store.canOpenDevice(in: first) && !store.canOpenDevice(in: second))
    #expect(model.canUseDirectory && model.canCheck(computer))
    store.update(second, phase: .background)
    store.changeAppLock(to: false, in: second)
    #expect(!model.accessLocked && device.lock.operation == nil)
    let key = try #require(model.session.begin(computer.id, preferences: Picture()))
    store.update(first, phase: .inactive)
    #expect(store.activeOwner == nil && store.inputOwner == first)
    #expect(!store.canOpenDevice(in: first) && model.session.key == key)
    store.update(first, phase: .active)
    store.update(first, phase: .active)
    #expect(store.activeOwner == first && store.canOpenDevice(in: first))
    #expect(device.requests == [.unlock, .unlock] && model.session.key == key)
    store.update(first, phase: .background)
    #expect(model.accessLocked && model.session.key == nil)
    store.update(second, phase: .active)
    #expect(!store.canOpenDevice(in: second))
    await device.lock.operation?.value
    #expect(store.canOpenDevice(in: second))
    let demo = Workspace(demoAt: .now)
    store.model = demo
    store.changeAppLock(to: false, in: second)
    #expect(!store.canOpenDevice(in: second) && device.lock.operation == nil)
    demo.controls.externalDisplay = true
    demo.connect(demo.library.pinned[0].id)
    let source = try #require(store.externalSource)
    store.update(second, phase: .background)
    device.failure = .cancelled
    store.update(first, phase: .active)
    await device.lock.operation?.value
    #expect(demo.canvas && demo.accessLocked && store.externalSource == nil)
    #expect(!store.ownsPicture(nil, owner: first, stream: source.stream))
    store.model = model
    #expect(model.accessLocked && device.writes.isEmpty)
}
