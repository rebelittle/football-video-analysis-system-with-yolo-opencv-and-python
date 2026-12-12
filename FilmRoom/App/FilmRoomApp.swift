import SwiftUI

@main
struct FilmRoomApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            LibraryView()
                .environment(model)
        }
    }
}
