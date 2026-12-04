import AVFoundation
import CoreAudio

@available(macOS 14.2, *)
final class SystemAudio {
    struct Input { let pid: pid_t; let bundleID: String }

    var onSamples: ([Float]) -> Void = { _ in }
    private var tap = AudioObjectID(kAudioObjectUnknown)
    private var device = AudioObjectID(kAudioObjectUnknown)
    private var proc: AudioDeviceIOProcID?
    private let queue = DispatchQueue(label: "friday.system-audio")
    private static let system = AudioObjectID(kAudioObjectSystemObject)

    func start() throws {
        guard tap == kAudioObjectUnknown else { return }
        let description = CATapDescription(stereoGlobalTapButExcludeProcesses: Self.processObject(getpid()).map { [$0] } ?? [])
        description.uuid = UUID()
        description.muteBehavior = .unmuted
        description.isPrivate = true
        do {
            try Self.check(AudioHardwareCreateProcessTap(description, &tap), "tap the Mac's audio")
            var stream = AudioStreamBasicDescription()
            try Self.read(tap, kAudioTapPropertyFormat, into: &stream)
            guard let format = AVAudioFormat(streamDescription: &stream) else { throw FridayError("The Mac's audio has no usable format.") }
            let output = try Self.defaultOutputUID()
            let settings: [String: Any] = [
                kAudioAggregateDeviceNameKey: "Friday Meeting Notes",
                kAudioAggregateDeviceUIDKey: UUID().uuidString,
                kAudioAggregateDeviceMainSubDeviceKey: output,
                kAudioAggregateDeviceIsPrivateKey: true,
                kAudioAggregateDeviceIsStackedKey: false,
                kAudioAggregateDeviceTapAutoStartKey: true,
                kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: output]],
                kAudioAggregateDeviceTapListKey: [[kAudioSubTapDriftCompensationKey: true, kAudioSubTapUIDKey: description.uuid.uuidString]],
            ]
            try Self.check(AudioHardwareCreateAggregateDevice(settings as CFDictionary, &device), "open the meeting audio device")
            let resample = Resampler(to: AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!)
            try Self.check(AudioDeviceCreateIOProcIDWithBlock(&proc, device, queue) { [weak self] _, input, _, _, _ in
                guard let self, let buffer = AVAudioPCMBuffer(pcmFormat: format, bufferListNoCopy: input, deallocator: nil) else { return }
                let samples = resample(buffer)
                if !samples.isEmpty { self.onSamples(samples) }
            }, "read the Mac's audio")
            try Self.check(AudioDeviceStart(device, proc), "start reading the Mac's audio")
        } catch {
            stop()
            throw error
        }
    }

    func stop() {
        if device != kAudioObjectUnknown {
            if let proc {
                AudioDeviceStop(device, proc)
                AudioDeviceDestroyIOProcID(device, proc)
            }
            AudioHardwareDestroyAggregateDevice(device)
        }
        if tap != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tap) }
        proc = nil
        device = AudioObjectID(kAudioObjectUnknown)
        tap = AudioObjectID(kAudioObjectUnknown)
    }

    static func microphoneUsers() -> [Input] {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList,
                                                 mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else { return [] }
        var objects = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &objects) == noErr else { return [] }
        return objects.compactMap { object in
            var running: UInt32 = 0
            guard (try? read(object, kAudioProcessPropertyIsRunningInput, into: &running)) != nil, running != 0 else { return nil }
            var pid: pid_t = -1
            try? read(object, kAudioProcessPropertyPID, into: &pid)
            var bundle: Unmanaged<CFString>?
            try? read(object, kAudioProcessPropertyBundleID, into: &bundle)
            return Input(pid: pid, bundleID: bundle?.takeRetainedValue() as String? ?? "")
        }
    }

    private static func processObject(_ pid: pid_t) -> AudioObjectID? {
        var pid = pid
        var object = AudioObjectID(kAudioObjectUnknown)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject,
                                                 mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(system, &address, UInt32(MemoryLayout<pid_t>.size), &pid, &size, &object)
        return status == noErr && object != kAudioObjectUnknown ? object : nil
    }

    private static func defaultOutputUID() throws -> String {
        var output = AudioObjectID(kAudioObjectUnknown)
        try read(system, kAudioHardwarePropertyDefaultSystemOutputDevice, into: &output)
        var uid: Unmanaged<CFString>?
        try read(output, kAudioDevicePropertyDeviceUID, into: &uid)
        guard let uid else { throw FridayError("The Mac has no audio output to listen to.") }
        return uid.takeRetainedValue() as String
    }

    private static func read<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, into value: inout T) throws {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size = UInt32(MemoryLayout<T>.size)
        try check(AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value), "read an audio setting")
    }

    private static func check(_ status: OSStatus, _ action: String) throws {
        guard status == noErr else { throw FridayError("Friday couldn't \(action) (Core Audio error \(status)).") }
    }
}
