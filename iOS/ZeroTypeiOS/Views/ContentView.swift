import SwiftUI

struct ContentView: View {
    @ObservedObject var controller: IOSAppController

    var body: some View {
        TabView(selection: $controller.selectedTab) {
            DictateView(controller: controller)
                .tabItem {
                    Label("받아쓰기", systemImage: "waveform.circle.fill")
                }
                .tag(IOSAppController.Tab.dictate)

            HistoryView(controller: controller)
                .tabItem {
                    Label("히스토리", systemImage: "clock.fill")
                }
                .tag(IOSAppController.Tab.history)

            IOSSettingsView(controller: controller)
                .tabItem {
                    Label("설정", systemImage: "gearshape.fill")
                }
                .tag(IOSAppController.Tab.settings)
        }
    }
}
