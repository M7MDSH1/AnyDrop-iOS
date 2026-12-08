import AVFoundation
import SwiftUI

@main
struct AnyDropApp: App {
    @State private var store = Store()
    @State private var browser = Browser()
    @Environment(\.scenePhase) private var phase

    init() {
        // Sound plays even when the iPhone is set to silent.
        try? AVAudioSession.sharedInstance().setCategory(.playback)
    }

    var body: some Scene {
        WindowGroup {
            TabView(selection: $store.screen) {
                Tab("Deck", systemImage: "arrow.down.circle", value: Store.Screen.deck) {
                    DeckView()
                }
                // In the Android app's order.
                Tab("Browser", systemImage: "globe", value: Store.Screen.browser) {
                    BrowserView()
                }
                Tab("Library", systemImage: "film.stack", value: Store.Screen.library) {
                    LibraryView()
                }
            }
            .environment(store)
            .environment(browser)
            .onOpenURL { store.open($0) }
            .onChange(of: phase, initial: true) {
                if phase == .active { store.reloadLibrary() }
            }
        }
    }
}
