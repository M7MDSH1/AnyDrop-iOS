import AVFoundation
import SwiftUI
import UIKit

@main
struct AnyDropApp: App {
    @UIApplicationDelegateAdaptor(AnyDropAppDelegate.self) private var appDelegate
    @State private var store = Store.shared
    @State private var browser = Browser()
    @State private var jukebox = Jukebox()
    @State private var updates = Updates()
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
            .environment(updates)
            .preferredColorScheme(appearance == 1 ? .light : appearance == 2 ? .dark : nil)
            .task { await updates.checkAtStart() }
            .alert("Update available", isPresented: Binding(get: { updates.offer != nil }, set: { if !$0 { updates.offer = nil } }),
                   presenting: updates.offer) { release in
                Button("Open page") { UIApplication.shared.open(release.page) }
                Button("Later", role: .cancel) { updates.later(release) }
                Button("Skip") { updates.skip(release) }
            } message: { release in
                Text("AnyDrop \(release.version) is ready. You have \(updates.version).")
            }
            .alert("Unable to update Photos export status", isPresented: Binding(
                get: { store.photos.journalError }, set: { store.photos.journalError = $0 })) {
                    Button("OK", role: .cancel) {}
                } message: {
                    Text("Your downloaded files are still in AnyDrop. Check available storage before retrying.")
                }
            .onOpenURL { store.open($0) }
            .onChange(of: phase, initial: true) {
                store.setActive(phase == .active)
            }
            .onChange(of: store.library) { jukebox.keep(store.library) }
        }
    }
}

final class AnyDropAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        guard identifier == BackgroundDownloader.identifier else {
            completionHandler()
            return
        }
        Store.shared.handleBackgroundEvents(completion: completionHandler)
    }
}
