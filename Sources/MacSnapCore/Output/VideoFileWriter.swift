import Foundation

/// Handles output path generation and finalization for video recordings
public final class VideoFileWriter {
    public static let shared = VideoFileWriter()

    private init() {}

    /// Moves a temp recording to its final output path and returns the final URL
    public func finalizeRecording(tempURL: URL, result: RecordingResult) throws -> URL {
        let config = ConfigManager.shared.config
        let filename = FilenameGenerator.shared.generateForRecording(result)
        let outputPath = try getOutputPath(
            filename: filename,
            mode: result.mode,
            format: config.recording.format,
            sourceApp: result.sourceApp
        )

        // Ensure parent directory exists
        let parentDir = outputPath.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parentDir, withIntermediateDirectories: true)

        try FileManager.default.moveItem(at: tempURL, to: outputPath)
        return outputPath
    }

    /// Gets the full output path for a recording
    public func getOutputPath(
        filename: String,
        mode: RecordingMode,
        format: RecordingFormat,
        sourceApp: String?
    ) throws -> URL {
        let config = ConfigManager.shared.config
        let baseDir = URL(fileURLWithPath: config.output.expandedDirectory)

        try FileManager.default.createDirectory(at: baseDir, withIntermediateDirectories: true)

        let subDir: String
        switch config.output.organize {
        case .flat:
            subDir = ""
        case .byDate:
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy-MM-dd"
            subDir = formatter.string(from: Date())
        case .byApp:
            if let app = sourceApp, !app.isEmpty {
                subDir = app.replacingOccurrences(of: "/", with: "-")
                    .replacingOccurrences(of: ":", with: "-")
            } else {
                subDir = "Unknown"
            }
        }

        var outputDir = baseDir
        if !subDir.isEmpty {
            outputDir = baseDir.appendingPathComponent(subDir)
            try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)
        }

        let fullFilename = "\(filename).\(format.fileExtension)"
        return outputDir.appendingPathComponent(fullFilename)
    }
}
