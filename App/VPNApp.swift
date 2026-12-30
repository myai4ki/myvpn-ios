import SwiftUI

@main
struct VPNApp: App {
    @StateObject private var store = DataStore()
    @StateObject private var vpn = VPNManager()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .environmentObject(vpn)
                .preferredColorScheme(store.settings.themeMode.colorScheme)
                .tint(store.settings.accent.color)
                .onAppear {
                    vpn.bind(store: store)
                }
                .onOpenURL { url in
                    handleIncomingURL(url)
                }
        }
    }

    private func handleIncomingURL(_ url: URL) {
        let raw = url.absoluteString
        Task {
            _ = await store.importInput(raw)
        }
    }
}
