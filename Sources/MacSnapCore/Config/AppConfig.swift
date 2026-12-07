import Foundation

/// Main configuration model for MacSnap
public struct AppConfig: Codable, Equatable {
    public var version: String
    public var output: OutputConfig
    public var capture: CaptureConfig
    public var shortcuts: ShortcutsConfig
    public var advanced: AdvancedConfig
    public var customRegion: CustomRegionConfig
    public var areaRegion: AreaRegionConfig
    public var recording: RecordingConfig

    public init(
        version: String = AppVersion.current,
        output: OutputConfig = OutputConfig(),
        capture: CaptureConfig = CaptureConfig(),
        shortcuts: ShortcutsConfig = ShortcutsConfig(),
        advanced: AdvancedConfig = AdvancedConfig(),
        customRegion: CustomRegionConfig = CustomRegionConfig(),
        areaRegion: AreaRegionConfig = AreaRegionConfig(),
        recording: RecordingConfig = RecordingConfig()
    ) {
        self.version = version
        self.output = output
        self.capture = capture
        self.shortcuts = shortcuts
        self.advanced = advanced
        self.customRegion = customRegion
        self.areaRegion = areaRegion
        self.recording = recording
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decodeIfPresent(String.self, forKey: .version) ?? AppVersion.current
        output = try container.decodeIfPresent(OutputConfig.self, forKey: .output) ?? OutputConfig()
        capture = try container.decodeIfPresent(CaptureConfig.self, forKey: .capture) ?? CaptureConfig()
        shortcuts = try container.decodeIfPresent(ShortcutsConfig.self, forKey: .shortcuts) ?? ShortcutsConfig()
        advanced = try container.decodeIfPresent(AdvancedConfig.self, forKey: .advanced) ?? AdvancedConfig()
        customRegion = try container.decodeIfPresent(CustomRegionConfig.self, forKey: .customRegion) ?? CustomRegionConfig()
        areaRegion = try container.decodeIfPresent(AreaRegionConfig.self, forKey: .areaRegion) ?? AreaRegionConfig()
        recording = try container.decodeIfPresent(RecordingConfig.self, forKey: .recording) ?? RecordingConfig()
    }

    private enum CodingKeys: String, CodingKey {
        case version, output, capture, shortcuts, advanced, customRegion, areaRegion, recording
    }
}

/// Output configuration
public struct OutputConfig: Codable, Equatable {
    public var directory: String
    public var format: ImageFormat
    public var jpgQuality: Int
    public var filenameTemplate: String
    public var organize: OrganizeMode
    public var clipboardEnabled: Bool
    public var fileEnabled: Bool

    public init(
        directory: String = "~/Pictures/macsnap",
        format: ImageFormat = .png,
        jpgQuality: Int = 90,
        filenameTemplate: String = "macsnap_{datetime}_{mode}",
        organize: OrganizeMode = .byDate,
        clipboardEnabled: Bool = true,
        fileEnabled: Bool = true
    ) {
        self.directory = directory
        self.format = format
        self.jpgQuality = jpgQuality
        self.filenameTemplate = filenameTemplate
        self.organize = organize
        self.clipboardEnabled = clipboardEnabled
        self.fileEnabled = fileEnabled
    }

    /// Returns the expanded directory path
    public var expandedDirectory: String {
        return NSString(string: directory).expandingTildeInPath
    }
}

/// Image format options
public enum ImageFormat: String, Codable, CaseIterable {
    case png
    case jpg
    case webp

    public var fileExtension: String {
        return rawValue
    }

    public var utType: String {
        switch self {
        case .png: return "public.png"
        case .jpg: return "public.jpeg"
        case .webp: return "org.webmproject.webp"
        }
    }
}

/// File organization mode
public enum OrganizeMode: String, Codable, CaseIterable {
    case flat
    case byDate = "by-date"
    case byApp = "by-app"

    public var displayName: String {
        switch self {
        case .flat: return "Flat (no subfolders)"
        case .byDate: return "By Date (YYYY-MM-DD)"
        case .byApp: return "By App"
        }
    }
}

/// Capture configuration
public struct CaptureConfig: Codable, Equatable {
    public var includeCursor: Bool
    public var includeShadow: Bool
    public var retinaScale: RetinaScale
    public var soundEnabled: Bool
    public var showNotification: Bool
    public var showPreview: Bool
    public var previewDuration: Double
    public var preserveHoverStates: Bool

    public init(
        includeCursor: Bool = false,
        includeShadow: Bool = true,
        retinaScale: RetinaScale = .auto,
        soundEnabled: Bool = false,
        showNotification: Bool = true,
        showPreview: Bool = true,
        previewDuration: Double = 5.0,
        preserveHoverStates: Bool = true
    ) {
        self.includeCursor = includeCursor
        self.includeShadow = includeShadow
        self.retinaScale = retinaScale
        self.soundEnabled = soundEnabled
        self.showNotification = showNotification
        self.showPreview = showPreview
        self.previewDuration = previewDuration
        self.preserveHoverStates = preserveHoverStates
    }

    // Custom decoder to handle missing fields with defaults
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        includeCursor = try container.decodeIfPresent(Bool.self, forKey: .includeCursor) ?? false
        includeShadow = try container.decodeIfPresent(Bool.self, forKey: .includeShadow) ?? true
        retinaScale = try container.decodeIfPresent(RetinaScale.self, forKey: .retinaScale) ?? .auto
        soundEnabled = try container.decodeIfPresent(Bool.self, forKey: .soundEnabled) ?? false
        showNotification = try container.decodeIfPresent(Bool.self, forKey: .showNotification) ?? true
        showPreview = try container.decodeIfPresent(Bool.self, forKey: .showPreview) ?? true
        previewDuration = try container.decodeIfPresent(Double.self, forKey: .previewDuration) ?? 5.0
        preserveHoverStates = try container.decodeIfPresent(Bool.self, forKey: .preserveHoverStates) ?? true
    }

    private enum CodingKeys: String, CodingKey {
        case includeCursor, includeShadow, retinaScale, soundEnabled, showNotification, showPreview, previewDuration, preserveHoverStates
    }
}

/// Retina scale options
public enum RetinaScale: String, Codable, CaseIterable {
    case auto
    case oneX = "1x"
    case twoX = "2x"

    public var displayName: String {
        switch self {
        case .auto: return "Auto (native)"
        case .oneX: return "1x (72 DPI)"
        case .twoX: return "2x (144 DPI)"
        }
    }
}

/// Shortcuts configuration
public struct ShortcutsConfig: Codable, Equatable {
    public var fullScreen: String
    public var areaSelect: String
    public var windowCapture: String
    public var customRegion: String
    public var recording: String
    public var enabled: Bool

    public init(
        fullScreen: String = "cmd+shift+1",
        areaSelect: String = "cmd+shift+2",
        windowCapture: String = "cmd+shift+3",
        customRegion: String = "cmd+shift+4",
        recording: String = "cmd+shift+5",
        enabled: Bool = true
    ) {
        self.fullScreen = fullScreen
        self.areaSelect = areaSelect
        self.windowCapture = windowCapture
        self.customRegion = customRegion
        self.recording = recording
        self.enabled = enabled
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        fullScreen = try container.decodeIfPresent(String.self, forKey: .fullScreen) ?? "cmd+shift+1"
        areaSelect = try container.decodeIfPresent(String.self, forKey: .areaSelect) ?? "cmd+shift+2"
        windowCapture = try container.decodeIfPresent(String.self, forKey: .windowCapture) ?? "cmd+shift+3"
        customRegion = try container.decodeIfPresent(String.self, forKey: .customRegion) ?? "cmd+shift+4"
        recording = try container.decodeIfPresent(String.self, forKey: .recording) ?? "cmd+shift+5"
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
    }

    private enum CodingKeys: String, CodingKey {
        case fullScreen, areaSelect, windowCapture, customRegion, recording, enabled
    }
}

/// Custom region configuration
public struct CustomRegionConfig: Codable, Equatable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double
    public var isSet: Bool

    public init(
        x: Double = 0,
        y: Double = 0,
        width: Double = 0,
        height: Double = 0,
        isSet: Bool = false
    ) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.isSet = isSet
    }

    public var rect: CGRect {
        return CGRect(x: x, y: y, width: width, height: height)
    }

    public mutating func setFromRect(_ rect: CGRect) {
        self.x = rect.origin.x
        self.y = rect.origin.y
        self.width = rect.width
        self.height = rect.height
        self.isSet = true
    }
}

/// Advanced configuration
public struct AdvancedConfig: Codable, Equatable {
    public var launchAtLogin: Bool
    public var showInDock: Bool
    public var showInMenuBar: Bool
    public var disableNativeShortcuts: Bool

    public init(
        launchAtLogin: Bool = false,
        showInDock: Bool = false,
        showInMenuBar: Bool = true,
        disableNativeShortcuts: Bool = true
    ) {
        self.launchAtLogin = launchAtLogin
        self.showInDock = showInDock
        self.showInMenuBar = showInMenuBar
        self.disableNativeShortcuts = disableNativeShortcuts
    }

    // Custom decoder to handle missing showInMenuBar field in existing configs
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        launchAtLogin = try container.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? false
        showInDock = try container.decodeIfPresent(Bool.self, forKey: .showInDock) ?? false
        showInMenuBar = try container.decodeIfPresent(Bool.self, forKey: .showInMenuBar) ?? true
        disableNativeShortcuts = try container.decodeIfPresent(Bool.self, forKey: .disableNativeShortcuts) ?? true
    }

    private enum CodingKeys: String, CodingKey {
        case launchAtLogin, showInDock, showInMenuBar, disableNativeShortcuts
    }
}

/// Recording format options
public enum RecordingFormat: String, Codable, CaseIterable {
    case mp4
    case mov

    public var fileExtension: String { rawValue }

    public var displayName: String {
        switch self {
        case .mp4: return "MP4 (H.264)"
        case .mov: return "MOV (HEVC)"
        }
    }
}

/// Recording quality preset
public enum RecordingQuality: String, Codable, CaseIterable {
    case low
    case medium
    case high

    public var displayName: String {
        switch self {
        case .low: return "Low"
        case .medium: return "Medium"
        case .high: return "High"
        }
    }
}

/// Recording configuration
public struct RecordingConfig: Codable, Equatable {
    public static let systemDefaultMicrophone = "default"

    public var format: RecordingFormat
    public var mode: RecordingMode
    public var systemAudio: Bool
    public var microphoneID: String?
    public var microphoneName: String?
    public var frameRate: Int
    public var quality: RecordingQuality
    public var showCursor: Bool
    public var filenameTemplate: String
    public var area: AreaRegionConfig

    public init(
        format: RecordingFormat = .mp4,
        mode: RecordingMode = .fullScreen,
        systemAudio: Bool = false,
        microphoneID: String? = nil,
        microphoneName: String? = nil,
        frameRate: Int = 30,
        quality: RecordingQuality = .high,
        showCursor: Bool = true,
        filenameTemplate: String = "macsnap_rec_{datetime}_{mode}",
        area: AreaRegionConfig = AreaRegionConfig()
    ) {
        self.format = format
        self.mode = mode
        self.systemAudio = systemAudio
        self.microphoneID = microphoneID
        self.microphoneName = microphoneName
        self.frameRate = frameRate
        self.quality = quality
        self.showCursor = showCursor
        self.filenameTemplate = filenameTemplate
        self.area = area
    }

    public var usesMicrophone: Bool { microphoneID != nil }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        format = try container.decodeIfPresent(RecordingFormat.self, forKey: .format) ?? .mp4
        mode = try container.decodeIfPresent(RecordingMode.self, forKey: .mode) ?? .fullScreen
        frameRate = try container.decodeIfPresent(Int.self, forKey: .frameRate) ?? 30
        quality = try container.decodeIfPresent(RecordingQuality.self, forKey: .quality) ?? .high
        showCursor = try container.decodeIfPresent(Bool.self, forKey: .showCursor) ?? true
        filenameTemplate = try container.decodeIfPresent(String.self, forKey: .filenameTemplate) ?? "macsnap_rec_{datetime}_{mode}"
        microphoneName = try container.decodeIfPresent(String.self, forKey: .microphoneName)
        area = try container.decodeIfPresent(AreaRegionConfig.self, forKey: .area) ?? AreaRegionConfig()

        let legacySource = try container.decodeIfPresent(String.self, forKey: .audioSource)
        if container.contains(.systemAudio) {
            systemAudio = try container.decode(Bool.self, forKey: .systemAudio)
        } else {
            systemAudio = legacySource == "system" || legacySource == "both"
        }
        if container.contains(.microphoneID) {
            microphoneID = try container.decodeIfPresent(String.self, forKey: .microphoneID)
        } else if legacySource == "microphone" || legacySource == "both" {
            microphoneID = RecordingConfig.systemDefaultMicrophone
        } else {
            microphoneID = nil
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(format, forKey: .format)
        try container.encode(mode, forKey: .mode)
        try container.encode(systemAudio, forKey: .systemAudio)
        try container.encode(microphoneID, forKey: .microphoneID)
        try container.encode(microphoneName, forKey: .microphoneName)
        try container.encode(frameRate, forKey: .frameRate)
        try container.encode(quality, forKey: .quality)
        try container.encode(showCursor, forKey: .showCursor)
        try container.encode(filenameTemplate, forKey: .filenameTemplate)
        try container.encode(area, forKey: .area)
    }

    private enum CodingKeys: String, CodingKey {
        case format, mode, systemAudio, microphoneID, microphoneName, frameRate, quality, showCursor, filenameTemplate, area
        case audioSource
    }
}

/// Area region configuration - persistent area capture region
public struct AreaRegionConfig: Codable, Equatable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double
    public var isSet: Bool

    public init(
        x: Double = 0,
        y: Double = 0,
        width: Double = 0,
        height: Double = 0,
        isSet: Bool = false
    ) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.isSet = isSet
    }

    public var rect: CGRect {
        return CGRect(x: x, y: y, width: width, height: height)
    }

    public mutating func setFromRect(_ rect: CGRect) {
        self.x = rect.origin.x
        self.y = rect.origin.y
        self.width = rect.width
        self.height = rect.height
        self.isSet = true
    }

    public mutating func reset() {
        self.x = 0
        self.y = 0
        self.width = 0
        self.height = 0
        self.isSet = false
    }
}
