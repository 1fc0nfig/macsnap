import Foundation
import ScreenCaptureKit
import AVFoundation
import CoreMedia

final class RecordingStreamOutput: NSObject, SCStreamOutput, AVCaptureAudioDataOutputSampleBufferDelegate {
    let queue = DispatchQueue(label: "com.macsnap.recording.samples", qos: .userInteractive)

    private let assetWriter: AVAssetWriter
    private let videoInput: AVAssetWriterInput
    private let systemAudioInput: AVAssetWriterInput?
    private let microphoneInput: AVAssetWriterInput?
    private let microphoneClock: CMClock?

    private var sessionStart: CMTime?
    private var lastVideoFrame: CMSampleBuffer?
    private var isStopping = false
    private(set) var videoFrameCount = 0

    init(
        assetWriter: AVAssetWriter,
        videoInput: AVAssetWriterInput,
        systemAudioInput: AVAssetWriterInput?,
        microphoneInput: AVAssetWriterInput?,
        microphoneClock: CMClock?
    ) {
        self.assetWriter = assetWriter
        self.videoInput = videoInput
        self.systemAudioInput = systemAudioInput
        self.microphoneInput = microphoneInput
        self.microphoneClock = microphoneClock
    }

    func markStopping() -> Int {
        queue.sync {
            isStopping = true
            holdLastFrame(until: CMClockGetTime(CMClockGetHostTimeClock()))
            lastVideoFrame = nil
            return videoFrameCount
        }
    }

    private func holdLastFrame(until stopTime: CMTime) {
        guard let lastVideoFrame, assetWriter.status == .writing,
              stopTime > lastVideoFrame.presentationTimeStamp,
              let imageBuffer = lastVideoFrame.imageBuffer,
              let format = lastVideoFrame.formatDescription else { return }

        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: stopTime, decodeTimeStamp: .invalid)
        var repeated: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: imageBuffer,
            formatDescription: format,
            sampleTiming: &timing,
            sampleBufferOut: &repeated
        )
        if let repeated, videoInput.isReadyForMoreMediaData, videoInput.append(repeated) {
            videoFrameCount += 1
        }
        assetWriter.endSession(atSourceTime: stopTime)
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard !isStopping, sampleBuffer.isValid, assetWriter.status == .writing else { return }

        switch type {
        case .screen:
            guard Self.isCompleteFrame(sampleBuffer), videoInput.isReadyForMoreMediaData else { return }
            let pts = sampleBuffer.presentationTimeStamp
            if sessionStart == nil {
                assetWriter.startSession(atSourceTime: pts)
                sessionStart = pts
            }
            if videoInput.append(sampleBuffer) {
                videoFrameCount += 1
                lastVideoFrame = sampleBuffer
            }
        case .audio:
            appendAudio(sampleBuffer, to: systemAudioInput)
        default:
            break
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard !isStopping, assetWriter.status == .writing else { return }
        let retimed = retimedToHostClock(sampleBuffer)
        appendAudio(AudioDownmix.mono(retimed) ?? retimed, to: microphoneInput)
    }

    private func appendAudio(_ sampleBuffer: CMSampleBuffer, to input: AVAssetWriterInput?) {
        guard let input, let sessionStart, sampleBuffer.isValid,
              CMSampleBufferDataIsReady(sampleBuffer),
              sampleBuffer.presentationTimeStamp >= sessionStart,
              input.isReadyForMoreMediaData else { return }
        input.append(sampleBuffer)
    }

    private func retimedToHostClock(_ sampleBuffer: CMSampleBuffer) -> CMSampleBuffer {
        guard let microphoneClock else { return sampleBuffer }
        let hostClock = CMClockGetHostTimeClock()
        if CFEqual(microphoneClock, hostClock) { return sampleBuffer }

        let original = sampleBuffer.presentationTimeStamp
        let converted = CMSyncConvertTime(original, from: microphoneClock, to: hostClock)
        guard converted.isValid, converted != original else { return sampleBuffer }

        let offset = converted - original
        guard var timings = try? sampleBuffer.sampleTimingInfos(), !timings.isEmpty else { return sampleBuffer }
        for index in timings.indices {
            timings[index].presentationTimeStamp = timings[index].presentationTimeStamp + offset
            timings[index].decodeTimeStamp = .invalid
        }
        var retimed: CMSampleBuffer?
        CMSampleBufferCreateCopyWithNewTiming(
            allocator: kCFAllocatorDefault,
            sampleBuffer: sampleBuffer,
            sampleTimingEntryCount: timings.count,
            sampleTimingArray: &timings,
            sampleBufferOut: &retimed
        )
        return retimed ?? sampleBuffer
    }

    private static func isCompleteFrame(_ sampleBuffer: CMSampleBuffer) -> Bool {
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let rawStatus = attachments.first?[.status] as? Int,
              let status = SCFrameStatus(rawValue: rawStatus) else { return false }
        return status == .complete && sampleBuffer.imageBuffer != nil
    }
}
