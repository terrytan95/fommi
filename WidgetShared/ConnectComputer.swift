import AppIntents
import Foundation
import Observation

// Foreground intents run in the app. Don't expose a connection URL to other apps.
struct ConnectComputer: AppIntent {
    static let title: LocalizedStringResource = "Connect"
    static let supportedModes: IntentModes = .foreground(.immediate)
    static let isDiscoverable = false
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    @Parameter(title: "Computer") var target: String

    init() {}
    init(_ route: WidgetRoute) { target = route.value }

    @MainActor
    func perform() async throws -> some IntentResult {
        WidgetRequest.shared.route = WidgetRoute(target)
        return .result()
    }
}

@MainActor @Observable
final class WidgetRequest {
    static let shared = WidgetRequest()
    var route: WidgetRoute?
}
