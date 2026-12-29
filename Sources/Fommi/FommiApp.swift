import SwiftUI

@main
struct FommiApp: App {
    var body: some Scene {
        Window("Fommi", id: "main") {
            ContentUnavailableView("Fommi", systemImage: "desktopcomputer",
                                   description: Text("Remote control is not available in this build."))
                .frame(width: 640, height: 420)
        }
    }
}
