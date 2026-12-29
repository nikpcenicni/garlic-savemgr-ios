import SwiftUI

@main
struct GarlicSaveMgrApp: App {
    @StateObject private var model = ManagerModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .tint(.accent)
                .preferredColorScheme(.dark)
        }
    }
}
