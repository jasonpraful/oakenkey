import SwiftUI

@main
struct TinyASRApp: App {
    @StateObject private var store = ModelStore.shared
    @AppStorage(LegalCopy.acceptanceKey) private var acceptedLegalVersion = ""

    var body: some Scene {
        WindowGroup {
            if acceptedLegalVersion != LegalCopy.currentVersion && !Self.skipInstallerForScreenshots {
                InstallerGateView {
                    acceptedLegalVersion = LegalCopy.currentVersion
                }
            } else {
                TabView {
                    HomeView()
                        .tabItem {
                            Label("Keyboard", systemImage: "keyboard")
                        }

                    LanguagesView()
                        .tabItem {
                            Label("Languages", systemImage: "globe")
                        }
                        .badge(store.activeDownloads.isEmpty ? nil : "\(store.activeDownloads.count)")
                }
                .environmentObject(store)
            }
        }
    }

    private static var skipInstallerForScreenshots: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-screenshotKeyboardPreview")
        #else
        false
        #endif
    }
}
