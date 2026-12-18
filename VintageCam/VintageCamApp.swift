import SwiftUI

@main
struct VintageCamApp: App {
    var body: some Scene {
        WindowGroup {
            #if DEBUG
            if ProcessInfo.processInfo.environment["VINTAGECAM_CAMERA_TEST"] == "1" {
                CameraDiagnosticsView()
            } else {
                EditorView()
            }
            #else
            EditorView()
            #endif
        }
    }
}
