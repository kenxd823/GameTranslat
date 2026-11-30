import Foundation

struct FrameEnvelope: Codable, Equatable {
    var sequence: Int
    var timestamp: TimeInterval
    var imageWidth: Int
    var imageHeight: Int
    var orientationRaw: UInt32
    var broadcastActive: Bool

    static func write(_ envelope: FrameEnvelope) {
        guard let url = AppConstants.latestFrameMetaURL,
              let data = try? JSONEncoder().encode(envelope) else {
            return
        }
        try? data.write(to: url, options: .atomic)
    }

    static func read() -> FrameEnvelope? {
        guard let url = AppConstants.latestFrameMetaURL,
              let data = try? Data(contentsOf: url),
              let envelope = try? JSONDecoder().decode(FrameEnvelope.self, from: data) else {
            return nil
        }
        return envelope
    }
}
