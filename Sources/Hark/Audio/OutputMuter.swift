import AudioToolbox
import CoreAudio
import Foundation

/// Silences the Mac's audio output while dictating, so music or a video does
/// not have to be paused by hand (and does not leak into the microphone).
///
/// It mutes the default output device and un-mutes that same device afterwards.
/// Output the user had already muted is left alone. Devices without a mute
/// switch get their volume set to zero and put back instead.
///
/// The Core Audio calls can take a few milliseconds (longer on Bluetooth), so
/// they run on a private serial queue and never hold up the dictation path.
enum OutputMuter {
    private static let queue = DispatchQueue(label: "hark.output-muter", qos: .userInitiated)
    /// What `mute()` changed, so `restore()` undoes exactly that. Queue-confined.
    nonisolated(unsafe) private static var muted: (device: AudioDeviceID, volume: Float32?)?

    static func mute() { queue.async { muteNow() } }
    static func restore() { queue.async { restoreNow() } }
    /// Blocks until the output is back (for app termination).
    static func restoreAndWait() { queue.sync { restoreNow() } }

    private static func muteNow() {
        guard muted == nil, let device = defaultOutputDevice() else { return }
        var muteAddress = address(kAudioDevicePropertyMute)
        if isSettable(device, &muteAddress) {
            // Already muted by the user: nothing to do, and nothing to undo later.
            guard let current: UInt32 = get(device, &muteAddress), current == 0 else { return }
            if set(device, &muteAddress, UInt32(1)) { muted = (device, nil) }
            return
        }
        var volumeAddress = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
        guard isSettable(device, &volumeAddress),
              let current: Float32 = get(device, &volumeAddress), current > 0 else { return }
        if set(device, &volumeAddress, Float32(0)) { muted = (device, current) }
    }

    private static func restoreNow() {
        guard let (device, volume) = muted else { return }
        muted = nil
        if let volume {
            var volumeAddress = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
            _ = set(device, &volumeAddress, volume)
        } else {
            var muteAddress = address(kAudioDevicePropertyMute)
            _ = set(device, &muteAddress, UInt32(0))
        }
    }

    // MARK: - Core Audio

    private static func defaultOutputDevice() -> AudioDeviceID? {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        guard let id: AudioDeviceID = get(AudioObjectID(kAudioObjectSystemObject), &addr),
              id != kAudioObjectUnknown else { return nil }
        return id
    }

    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioDevicePropertyScopeOutput,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    private static func isSettable(_ object: AudioObjectID, _ addr: inout AudioObjectPropertyAddress) -> Bool {
        guard AudioObjectHasProperty(object, &addr) else { return false }
        var settable: DarwinBoolean = false
        return AudioObjectIsPropertySettable(object, &addr, &settable) == noErr && settable.boolValue
    }

    private static func get<T>(_ object: AudioObjectID, _ addr: inout AudioObjectPropertyAddress) -> T? {
        var size = UInt32(MemoryLayout<T>.size)
        let value = UnsafeMutablePointer<T>.allocate(capacity: 1)
        defer { value.deallocate() }
        guard AudioObjectGetPropertyData(object, &addr, 0, nil, &size, value) == noErr else { return nil }
        return value.pointee
    }

    private static func set<T>(_ object: AudioObjectID, _ addr: inout AudioObjectPropertyAddress, _ value: T) -> Bool {
        withUnsafePointer(to: value) { pointer in
            AudioObjectSetPropertyData(object, &addr, 0, nil, UInt32(MemoryLayout<T>.size), pointer) == noErr
        }
    }
}
