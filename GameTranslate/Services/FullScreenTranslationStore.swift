import Foundation
import UIKit

struct FullScreenOverlaySession: Identifiable {
    let id = UUID()
    let originalImage: UIImage
    let annotatedImage: UIImage
    let blocks: [TranslatedTextBlock]
    let ocrMs: Int
    let translateMs: Int
    let providerName: String
}

/// Shared observable store so AppIntents (Back Tap / Shortcuts) and TestSandboxView
/// can both present the interactive Full-Screen In-Place Translation Viewer.
@MainActor
final class FullScreenTranslationStore: ObservableObject {
    static let shared = FullScreenTranslationStore()

    @Published var activeSession: FullScreenOverlaySession?

    func present(_ session: FullScreenOverlaySession) {
        activeSession = session
    }

    func dismiss() {
        activeSession = nil
    }
}
