import SwiftUI

struct ContentView: View {
    @ObservedObject var coordinator: TranslationCoordinator
    @ObservedObject private var fullScreenStore = FullScreenTranslationStore.shared

    var body: some View {
        TabView {
            LiveControlView(
                coordinator: coordinator,
                pipManager: coordinator.pipManager
            )
            .tabItem {
                Label("ควบคุม", systemImage: "play.rectangle.on.rectangle")
            }

            TestSandboxView(coordinator: coordinator)
                .tabItem {
                    Label("ทดสอบ", systemImage: "wand.and.stars")
                }

            SettingsView(coordinator: coordinator)
                .tabItem {
                    Label("ตั้งค่า", systemImage: "slider.horizontal.3")
                }

            GuideView()
                .tabItem {
                    Label("วิธีใช้", systemImage: "book.pages")
                }
        }
        .fullScreenCover(item: $fullScreenStore.activeSession) { session in
            FullScreenOverlayView(session: session) {
                fullScreenStore.dismiss()
            }
        }
    }
}
