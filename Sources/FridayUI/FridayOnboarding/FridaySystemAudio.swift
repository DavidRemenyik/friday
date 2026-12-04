import AudioToolbox
import CoreAudio

public enum FridaySystemAudio {
    public struct OutputState: Equatable, Sendable {
        public let percent: Int
        public let muted: Bool
        public init(percent: Int, muted: Bool) {
            self.percent = percent
            self.muted = muted
        }
    }

    public static func defaultOutputDevice() -> AudioDeviceID? {
        var device = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
        guard status == noErr, device != kAudioObjectUnknown else { return nil }
        return device
    }

    public static func readOutputVolume() -> OutputState? {
        guard let device = defaultOutputDevice() else { return nil }
        let muted = readMute(device: device) ?? false
        if let scalar = readScalar(device: device) {
            return OutputState(percent: Int((max(0, min(1, scalar)) * 100).rounded()), muted: muted)
        }
        return nil
    }

    @discardableResult
    public static func setOutputVolume(percent: Int, unmute: Bool = true) -> Bool {
        guard let device = defaultOutputDevice() else { return false }
        if unmute { _ = setMute(device: device, muted: false) }
        let scalar = Float32(max(0, min(100, percent))) / 100.0
        return setScalar(device: device, scalar: scalar)
    }

    @discardableResult
    public static func restoreOutputVolume(_ state: OutputState) -> Bool {
        guard let device = defaultOutputDevice() else { return false }
        let volOK = setScalar(device: device, scalar: Float32(max(0, min(100, state.percent))) / 100.0)
        _ = setMute(device: device, muted: state.muted)
        return volOK
    }

    private static func readMute(device: AudioDeviceID) -> Bool? {
        for element in [kAudioObjectPropertyElementMain, UInt32(1)] {
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyMute,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: element
            )
            guard AudioObjectHasProperty(device, &address) else { continue }
            var muted: UInt32 = 0
            var size = UInt32(MemoryLayout<UInt32>.size)
            if AudioObjectGetPropertyData(device, &address, 0, nil, &size, &muted) == noErr {
                return muted != 0
            }
        }
        return nil
    }

    private static func setMute(device: AudioDeviceID, muted: Bool) -> Bool {
        var value: UInt32 = muted ? 1 : 0
        var anySet = false
        for element in [kAudioObjectPropertyElementMain, UInt32(1), UInt32(2)] {
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyMute,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: element
            )
            guard AudioObjectHasProperty(device, &address) else { continue }
            var settable = DarwinBoolean(false)
            guard AudioObjectIsPropertySettable(device, &address, &settable) == noErr, settable.boolValue else { continue }
            if AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value) == noErr {
                anySet = true
                if element == kAudioObjectPropertyElementMain { break }
            }
        }
        return anySet
    }

    private static func readScalar(device: AudioDeviceID) -> Float32? {
        var virtualAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectHasProperty(device, &virtualAddress) {
            var volume: Float32 = 0
            var size = UInt32(MemoryLayout<Float32>.size)
            if AudioObjectGetPropertyData(device, &virtualAddress, 0, nil, &size, &volume) == noErr {
                return volume
            }
        }
        for element in [kAudioObjectPropertyElementMain, UInt32(1), UInt32(2)] {
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: element
            )
            guard AudioObjectHasProperty(device, &address) else { continue }
            var volume: Float32 = 0
            var size = UInt32(MemoryLayout<Float32>.size)
            if AudioObjectGetPropertyData(device, &address, 0, nil, &size, &volume) == noErr {
                return volume
            }
        }
        return nil
    }

    private static func setScalar(device: AudioDeviceID, scalar: Float32) -> Bool {
        var value = scalar
        let size = UInt32(MemoryLayout<Float32>.size)
        var virtualAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectHasProperty(device, &virtualAddress) {
            var settable = DarwinBoolean(false)
            if AudioObjectIsPropertySettable(device, &virtualAddress, &settable) == noErr, settable.boolValue,
               AudioObjectSetPropertyData(device, &virtualAddress, 0, nil, size, &value) == noErr {
                return true
            }
        }
        var anySet = false
        for element in [kAudioObjectPropertyElementMain, UInt32(1), UInt32(2)] {
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: element
            )
            guard AudioObjectHasProperty(device, &address) else { continue }
            var settable = DarwinBoolean(false)
            guard AudioObjectIsPropertySettable(device, &address, &settable) == noErr, settable.boolValue else { continue }
            if AudioObjectSetPropertyData(device, &address, 0, nil, size, &value) == noErr {
                anySet = true
                if element == kAudioObjectPropertyElementMain { break }
            }
        }
        return anySet
    }
}
