import Foundation
import CoreGraphics

/// Recording mode types (subset of capture modes that support recording)
public enum RecordingMode: String, Codable, CaseIterable {
    case fullScreen = "full"
    case area = "area"
    case window = "window"

    public var displayName: String {
        switch self {
        case .fullScreen: return "Full Screen"
        case .area: return "Selected Area"
        case .window: return "Window"
        }
    }
}

/// Result of a recording operation
public struct RecordingResult {
    public let fileURL: URL
    public let mode: RecordingMode
    public let duration: TimeInterval
    public let captureRect: CGRect
    public let timestamp: Date
    public let sourceApp: String?

    public init(
        fileURL: URL,
        mode: RecordingMode,
        duration: TimeInterval,
        captureRect: CGRect,
        timestamp: Date = Date(),
        sourceApp: String? = nil
    ) {
        self.fileURL = fileURL
        self.mode = mode
        self.duration = duration
        self.captureRect = captureRect
        self.timestamp = timestamp
        self.sourceApp = sourceApp
    }
}
