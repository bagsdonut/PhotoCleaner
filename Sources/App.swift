import SwiftUI

@main
struct PhotoCleanerApp: App {
    @StateObject private var library = Library()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(library)
        }
    }
}
