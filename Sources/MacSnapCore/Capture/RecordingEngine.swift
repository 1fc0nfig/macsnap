import Foundation
import ScreenCaptureKit
import AVFoundation
import CoreMedia
import AppKit

public enum RecordingState: Equatable {
    case idle
    case starting
    case recording
    case stopping
}

public protocol RecordingEngineDelegate: AnyObject {
    func recordingDidStart()
    func recordingDidStop(fileURL: URL)
    func recordingDidFail(error: Error)
    func recordingDurationUpdated(_ seconds: TimeInterval)
}

public enum RecordingError: Error, LocalizedError {
    case alreadyRecording
    case notRecording
    case noDisplayFound
    case noWindowFound
    case noMicrophoneFound
    case emptyRecording
    case streamSetupFailed(String)
    case writerSetupFailed(String)
    case permissionDenied
    case microphonePermissionDenied

    public var errorDescription: String? {
        switch self {
        case .alreadyRecording: return "A recording is already in progress"
        case .notRecording: return "No recording is in progress"
        case .noDisplayFound: return "Could not find the display to record"
        case .noWindowFound: return "Could not find the window to record"
        case .noMicrophoneFound: return "No microphone is connected"
        case .emptyRecording: return "The recording stopped before any frame was captured"
        case .streamSetupFailed(let msg): return "Could not start the screen stream: \(msg)"
        case .writerSetupFailed(let msg): return "Could not write the video file: \(msg)"
        case .permissionDenied: return "Screen recording permission is required"
        case .microphonePermissionDenied: return "MacSnap has no access to the microphone"
        }
    }
}

public struct RecordingTarget {
    public let filter: SCContentFilter
    public let sourceRect: CGRect?
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let captureRect: CGRect
    public let sourceApp: String?
}

public final class RecordingEngine: NSObject {
    public static let shared = RecordingEngine()

    public weak var delegate: RecordingEngineDelegate?
    public private(set) var state: RecordingState = .idle
    public private(set) var currentDuration: TimeInterval = 0

    private var stream: SCStream?
    private var streamOutput: RecordingStreamOutput?
    private var assetWriter: AVAssetWriter?
    private var writerInputs: [AVAssetWriterInput] = []
    private var microphoneSession: AVCaptureSession?

    private var tempOutputURL: URL?
    private var durationTimer: Timer?
    private var startTime: Date?
    private var recordingMode: RecordingMode = .fullScreen
    private var recordingRect: CGRect = .zero
    private var recordingSourceApp: String?

    public var isRecording: Bool { state == .recording }

    private override init() { super.init() }

    public func startRecording(
        mode: RecordingMode,
        rect: CGRect? = nil,
        windowID: CGWindowID? = nil
    ) async throws {
        guard state == .idle else { throw RecordingError.alreadyRecording }
        state = .starting

        do {
            try await start(mode: mode, rect: rect, windowID: windowID)
        } catch {
            teardown()
            throw error
        }

        await MainActor.run {
            self.state = .recording
            self.startTime = Date()
            self.startDurationTimer()
            self.delegate?.recordingDidStart()
        }
    }

    private func start(mode: RecordingMode, rect: CGRect?, windowID: CGWindowID?) async throws {
        guard CaptureEngine.shared.hasScreenCapturePermission() else {
            throw RecordingError.permissionDenied
        }

        let config = ConfigManager.shared.config.recording

        var microphone: AVCaptureDevice?
        if config.usesMicrophone {
            try await Self.ensureMicrophoneAccess()
            guard let device = AudioInputDevices.resolve(config.microphoneID) else {
                throw RecordingError.noMicrophoneFound
            }
            microphone = device
        }

        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        let target = try Self.makeTarget(mode: mode, rect: rect, windowID: windowID, content: content)
        Logger.info("Recording \(mode.rawValue): \(target.pixelWidth)x\(target.pixelHeight) px, region \(target.captureRect), source \(target.sourceRect.map { "\($0)" } ?? "full")")

        let streamConfig = SCStreamConfiguration()
        streamConfig.width = target.pixelWidth
        streamConfig.height = target.pixelHeight
        if let sourceRect = target.sourceRect {
            streamConfig.sourceRect = sourceRect
        }
        streamConfig.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(config.frameRate))
        streamConfig.queueDepth = 6
        streamConfig.showsCursor = config.showCursor
        streamConfig.pixelFormat = kCVPixelFormatType_32BGRA
        streamConfig.capturesAudio = config.systemAudio
        if config.systemAudio {
            streamConfig.excludesCurrentProcessAudio = true
            streamConfig.sampleRate = 48000
            streamConfig.channelCount = 2
        }

        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("macsnap_rec_\(UUID().uuidString).\(config.format.fileExtension)")
        tempOutputURL = tempURL

        let writer = try AVAssetWriter(outputURL: tempURL, fileType: config.format == .mp4 ? .mp4 : .mov)
        assetWriter = writer

        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings(config: config, target: target))
        videoInput.expectsMediaDataInRealTime = true
        try add(videoInput, to: writer)

        var systemAudioInput: AVAssetWriterInput?
        if config.systemAudio {
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: Self.aacSettings(channels: 2, bitRate: 160_000))
            input.expectsMediaDataInRealTime = true
            try add(input, to: writer)
            systemAudioInput = input
        }

        var microphoneInput: AVAssetWriterInput?
        var captureSession: AVCaptureSession?
        var audioOutput: AVCaptureAudioDataOutput?
        if let microphone {
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: Self.aacSettings(channels: 1, bitRate: 96_000))
            input.expectsMediaDataInRealTime = true
            try add(input, to: writer)
            microphoneInput = input

            let session = AVCaptureSession()
            let deviceInput = try AVCaptureDeviceInput(device: microphone)
            guard session.canAddInput(deviceInput) else {
                throw RecordingError.streamSetupFailed("Cannot use microphone \(microphone.localizedName)")
            }
            session.addInput(deviceInput)
            let output = AVCaptureAudioDataOutput()
            output.audioSettings = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: 48000,
                AVLinearPCMBitDepthKey: 32,
                AVLinearPCMIsFloatKey: true,
                AVLinearPCMIsNonInterleaved: false
            ]
            guard session.canAddOutput(output) else {
                throw RecordingError.streamSetupFailed("Cannot read audio from \(microphone.localizedName)")
            }
            session.addOutput(output)
            captureSession = session
            audioOutput = output
            Logger.info("Recording microphone: \(microphone.localizedName)")
        }

        let sink = RecordingStreamOutput(
            assetWriter: writer,
            videoInput: videoInput,
            systemAudioInput: systemAudioInput,
            microphoneInput: microphoneInput,
            microphoneClock: captureSession?.synchronizationClock
        )
        streamOutput = sink
        writerInputs = [videoInput] + [systemAudioInput, microphoneInput].compactMap { $0 }

        let scStream = SCStream(filter: target.filter, configuration: streamConfig, delegate: self)
        stream = scStream
        try scStream.addStreamOutput(sink, type: .screen, sampleHandlerQueue: sink.queue)
        if config.systemAudio {
            try scStream.addStreamOutput(sink, type: .audio, sampleHandlerQueue: sink.queue)
        }
        audioOutput?.setSampleBufferDelegate(sink, queue: sink.queue)

        guard writer.startWriting() else {
            throw RecordingError.writerSetupFailed(writer.error?.localizedDescription ?? "unknown error")
        }

        do {
            try await scStream.startCapture()
        } catch {
            stream = nil
            throw RecordingError.streamSetupFailed(error.localizedDescription)
        }

        if let captureSession {
            captureSession.startRunning()
            microphoneSession = captureSession
        }

        recordingMode = mode
        recordingRect = target.captureRect
        recordingSourceApp = target.sourceApp
    }

    public func stopRecording() {
        guard state == .recording else { return }
        state = .stopping

        durationTimer?.invalidate()
        durationTimer = nil

        let duration = startTime.map { Date().timeIntervalSince($0) } ?? currentDuration
        let mode = recordingMode
        let rect = recordingRect
        let sourceApp = recordingSourceApp
        let frames = streamOutput?.markStopping() ?? 0

        Task {
            if let stream = self.stream {
                try? await stream.stopCapture()
            }
            self.microphoneSession?.stopRunning()

            guard let writer = self.assetWriter, let tempURL = self.tempOutputURL else {
                await self.finish(.failure(RecordingError.notRecording))
                return
            }
            guard frames > 0 else {
                writer.cancelWriting()
                await self.finish(.failure(RecordingError.emptyRecording))
                return
            }

            self.writerInputs.forEach { $0.markAsFinished() }
            await writer.finishWriting()

            guard writer.status == .completed else {
                let message = writer.error?.localizedDescription ?? "status \(writer.status.rawValue)"
                await self.finish(.failure(RecordingError.writerSetupFailed(message)))
                return
            }

            do {
                let finalURL = try VideoFileWriter.shared.finalizeRecording(
                    tempURL: tempURL,
                    result: RecordingResult(
                        fileURL: tempURL,
                        mode: mode,
                        duration: duration,
                        captureRect: rect,
                        sourceApp: sourceApp
                    )
                )
                self.tempOutputURL = nil
                await self.finish(.success(finalURL))
            } catch {
                await self.finish(.failure(error))
            }
        }
    }

    @MainActor
    private func finish(_ result: Result<URL, Error>) {
        teardown()
        switch result {
        case .success(let url):
            Logger.info("Recording saved: \(url.path)")
            delegate?.recordingDidStop(fileURL: url)
        case .failure(let error):
            Logger.error("Recording failed: \(error.localizedDescription)")
            delegate?.recordingDidFail(error: error)
        }
    }

    private func teardown() {
        durationTimer?.invalidate()
        durationTimer = nil
        if let stream {
            Task { try? await stream.stopCapture() }
        }
        microphoneSession?.stopRunning()
        if let assetWriter, assetWriter.status == .writing {
            assetWriter.cancelWriting()
        }
        if let tempOutputURL {
            try? FileManager.default.removeItem(at: tempOutputURL)
        }
        stream = nil
        streamOutput = nil
        assetWriter = nil
        writerInputs = []
        microphoneSession = nil
        tempOutputURL = nil
        startTime = nil
        currentDuration = 0
        recordingSourceApp = nil
        state = .idle
    }

    private func add(_ input: AVAssetWriterInput, to writer: AVAssetWriter) throws {
        guard writer.canAdd(input) else {
            throw RecordingError.writerSetupFailed("Cannot add \(input.mediaType.rawValue) track")
        }
        writer.add(input)
    }

    private func startDurationTimer() {
        durationTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            guard let self, let start = self.startTime else { return }
            self.currentDuration = Date().timeIntervalSince(start)
            self.delegate?.recordingDurationUpdated(self.currentDuration)
        }
    }

    private func videoSettings(config: RecordingConfig, target: RecordingTarget) -> [String: Any] {
        let codec: AVVideoCodecType = config.format == .mp4 ? .h264 : .hevc
        let pixels = target.pixelWidth * target.pixelHeight
        let bitsPerPixel: Double
        switch config.quality {
        case .low: bitsPerPixel = 0.05
        case .medium: bitsPerPixel = 0.1
        case .high: bitsPerPixel = 0.2
        }
        let bitRate = Int(Double(pixels * config.frameRate) * bitsPerPixel)
        var compression: [String: Any] = [
            AVVideoAverageBitRateKey: max(bitRate, 1_000_000),
            AVVideoExpectedSourceFrameRateKey: config.frameRate,
            AVVideoMaxKeyFrameIntervalKey: config.frameRate * 2
        ]
        if codec == .h264 {
            compression[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel
        }
        return [
            AVVideoCodecKey: codec,
            AVVideoWidthKey: target.pixelWidth,
            AVVideoHeightKey: target.pixelHeight,
            AVVideoCompressionPropertiesKey: compression
        ]
    }

    private static func aacSettings(channels: Int, bitRate: Int) -> [String: Any] {
        [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 48000,
            AVNumberOfChannelsKey: channels,
            AVEncoderBitRateKey: bitRate
        ]
    }

    private static func ensureMicrophoneAccess() async throws {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            return
        case .notDetermined:
            if await AVCaptureDevice.requestAccess(for: .audio) { return }
            throw RecordingError.microphonePermissionDenied
        default:
            throw RecordingError.microphonePermissionDenied
        }
    }

    static func makeTarget(
        mode: RecordingMode,
        rect: CGRect?,
        windowID: CGWindowID?,
        content: SCShareableContent
    ) throws -> RecordingTarget {
        let myBundleID = Bundle.main.bundleIdentifier ?? "com.macsnap.app"
        let myApps = content.applications.filter { $0.bundleIdentifier == myBundleID }
        func displayFilter(_ display: SCDisplay) -> SCContentFilter {
            SCContentFilter(display: display, excludingApplications: myApps, exceptingWindows: [])
        }

        switch mode {
        case .fullScreen:
            let displayID = CaptureEngine.shared.displayAtCursor()
            guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
                throw RecordingError.noDisplayFound
            }
            let scale = backingScale(for: displayID)
            return RecordingTarget(
                filter: displayFilter(display),
                sourceRect: nil,
                pixelWidth: even(CGFloat(display.width) * scale),
                pixelHeight: even(CGFloat(display.height) * scale),
                captureRect: display.frame,
                sourceApp: nil
            )

        case .area:
            guard let rect, rect.width >= 2, rect.height >= 2 else {
                throw RecordingError.streamSetupFailed("No area selected")
            }
            let displayID = displayContaining(CGPoint(x: rect.midX, y: rect.midY))
            guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
                throw RecordingError.noDisplayFound
            }
            let local = localRect(rect, displayBounds: CGDisplayBounds(displayID))
            let scale = backingScale(for: displayID)
            return RecordingTarget(
                filter: displayFilter(display),
                sourceRect: local,
                pixelWidth: even(local.width * scale),
                pixelHeight: even(local.height * scale),
                captureRect: rect,
                sourceApp: nil
            )

        case .window:
            guard let windowID,
                  let window = content.windows.first(where: { $0.windowID == windowID }) else {
                throw RecordingError.noWindowFound
            }
            let scale = backingScale(for: displayContaining(CGPoint(x: window.frame.midX, y: window.frame.midY)))
            return RecordingTarget(
                filter: SCContentFilter(desktopIndependentWindow: window),
                sourceRect: nil,
                pixelWidth: even(window.frame.width * scale),
                pixelHeight: even(window.frame.height * scale),
                captureRect: window.frame,
                sourceApp: window.owningApplication?.applicationName
            )
        }
    }

    static func localRect(_ globalRect: CGRect, displayBounds: CGRect) -> CGRect {
        let clipped = globalRect.intersection(displayBounds)
        let usable = clipped.isNull ? globalRect : clipped
        return CGRect(
            x: usable.minX - displayBounds.minX,
            y: usable.minY - displayBounds.minY,
            width: usable.width,
            height: usable.height
        ).integral
    }

    static func even(_ value: CGFloat) -> Int {
        let rounded = Int(value.rounded())
        return max(2, rounded - rounded % 2)
    }

    private static func displayContaining(_ point: CGPoint) -> CGDirectDisplayID {
        var displayID: CGDirectDisplayID = CGMainDisplayID()
        var count: UInt32 = 0
        CGGetDisplaysWithPoint(point, 1, &displayID, &count)
        return count > 0 ? displayID : CGMainDisplayID()
    }

    private static func backingScale(for displayID: CGDirectDisplayID) -> CGFloat {
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        let screen = NSScreen.screens.first { ($0.deviceDescription[key] as? CGDirectDisplayID) == displayID }
        return screen?.backingScaleFactor ?? 2.0
    }
}

// MARK: - SCStreamDelegate

extension RecordingEngine: SCStreamDelegate {
    public func stream(_ stream: SCStream, didStopWithError error: Error) {
        Logger.error("SCStream stopped with error: \(error.localizedDescription)")
        if state == .recording {
            DispatchQueue.main.async { [weak self] in
                self?.stopRecording()
            }
        }
    }
}
