import SwiftUI

private enum AppTab { case keyboard, languages }

@main
struct TinyASRApp: App {
    @StateObject private var store = ModelStore.shared
    @State private var tab = AppTab.keyboard
    @AppStorage(LegalCopy.acceptanceKey) private var acceptedLegalVersion = ""

    var body: some Scene {
        WindowGroup {
            if acceptedLegalVersion != LegalCopy.currentVersion && !Self.skipInstallerForScreenshots {
                InstallerGateView {
                    acceptedLegalVersion = LegalCopy.currentVersion
                }
            } else {
                TabView(selection: $tab) {
                    HomeView(onShowLanguages: { tab = .languages })
                        .tabItem {
                            Label("Keyboard", systemImage: "keyboard")
                        }
                        .tag(AppTab.keyboard)

                    LanguagesView()
                        .tabItem {
                            Label("Languages", systemImage: "globe")
                        }
                        .badge(store.activeDownloads.isEmpty ? nil : "\(store.activeDownloads.count)")
                        .tag(AppTab.languages)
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
