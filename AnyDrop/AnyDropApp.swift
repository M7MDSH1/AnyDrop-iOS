import AVFoundation
import SwiftUI

@main
struct AnyDropApp: App {
    @State private var store = Store()
    @State private var browser = Browser()
    @State private var jukebox = Jukebox()
    /// Settings › Appearance: 0 follows the system, 1 light, 2 dark.
    @AppStorage("appearance") private var appearance = 0
    @Environment(\.scenePhase) private var phase

    init() {
        // Sound plays even when the iPhone is set to silent.
        try? AVAudioSession.sharedInstance().setCategory(.playback)
    }

    var body: some Scene {
        WindowGroup {
            // In the Android app's order.
            TabView(selection: $store.screen) {
                Tab("Deck", systemImage: "arrow.down.circle", value: Store.Screen.deck) {
                    DeckView()
                }
                Tab("Browser", systemImage: "globe", value: Store.Screen.browser) {
                    BrowserView()
                }
                Tab("Library", systemImage: "film.stack", value: Store.Screen.library) {
                    LibraryView()
                }
                Tab("Audio", systemImage: "headphones", value: Store.Screen.audio) {
                    AudioView()
                }
                Tab("Settings", systemImage: "gearshape", value: Store.Screen.settings) {
                    SettingsView()
                }
            }
            // The asset catalog's AccentColor stopped reaching the tab bar and plain buttons when the Browser came.
            .tint(Color.tangerineText)
            .environment(store)
            .environment(browser)
            .environment(jukebox)
            .preferredColorScheme(appearance == 1 ? .light : appearance == 2 ? .dark : nil)
            .onOpenURL { store.open($0) }
            .onChange(of: phase, initial: true) {
                if phase == .active { store.reloadLibrary() }
            }
            .onChange(of: store.library) { jukebox.keep(store.library) }
        }
    }
}
