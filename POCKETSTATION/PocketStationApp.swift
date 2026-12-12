import SwiftUI

@main
struct PocketStationApp: App {
    @StateObject private var library = GameLibrary()
    var body: some Scene {
        WindowGroup {
            ContentView().environmentObject(library).preferredColorScheme(.dark)
        }
    }
}
