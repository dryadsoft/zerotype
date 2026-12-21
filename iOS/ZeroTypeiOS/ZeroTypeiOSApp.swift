import SwiftUI

@main
struct ZeroTypeiOSApp: App {
    @StateObject private var controller = IOSAppController()

    var body: some Scene {
        WindowGroup {
            ContentView(controller: controller)
                .onOpenURL { url in
                    controller.handleIncomingURL(url)
                }
        }
    }
}
