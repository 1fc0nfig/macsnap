import AVFoundation

public struct AudioInputDevice: Equatable {
    public let id: String
    public let name: String
}

public enum AudioInputDevices {
    public static func available() -> [AudioInputDevice] {
        let types: [AVCaptureDevice.DeviceType]
        if #available(macOS 14.0, *) {
            types = [.microphone, .external]
        } else {
            types = [.builtInMicrophone, .externalUnknown]
        }
        let session = AVCaptureDevice.DiscoverySession(deviceTypes: types, mediaType: .audio, position: .unspecified)
        return session.devices.map { AudioInputDevice(id: $0.uniqueID, name: $0.localizedName) }
    }

    public static func systemDefault() -> AudioInputDevice? {
        guard let device = AVCaptureDevice.default(for: .audio) else { return nil }
        return AudioInputDevice(id: device.uniqueID, name: device.localizedName)
    }

    public static func resolve(_ microphoneID: String?) -> AVCaptureDevice? {
        guard let microphoneID else { return nil }
        if microphoneID != RecordingConfig.systemDefaultMicrophone,
           let device = AVCaptureDevice(uniqueID: microphoneID) {
            return device
        }
        return AVCaptureDevice.default(for: .audio)
    }
}
