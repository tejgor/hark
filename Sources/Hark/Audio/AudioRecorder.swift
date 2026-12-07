import AVFoundation
import CoreAudio
import AudioToolbox

/// Captures the mic straight into a 16 kHz mono Float32 buffer in memory
/// (Phonon-2's native input), so there is no file I/O and no resampling step
/// at key-up. Conversion happens in the tap, chunk by chunk, while you speak.
final class AudioRecorder {
    static let sampleRate: Double = 16_000

    /// Called on the audio thread with a 0...1 level for the HUD meter.
    var onLevel: ((Float) -> Void)?

    private let engine = AVAudioEngine()
    private var converter: AVAudioConverter?
    private let outFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: AudioRecorder.sampleRate, channels: 1, interleaved: false)!

    private let lock = NSLock()
    private var samples: [Float] = []
    private var capturing = false
    private var tapInstalled = false
    private var tapSeconds: Double = 0

    /// How much audio each tap callback actually carries. macOS treats the
    /// requested buffer size as a hint, and this bounds how stale the newest
    /// captured sample can be at key-up.
    var tapBufferSeconds: Double {
        lock.lock(); defer { lock.unlock() }
        return tapSeconds
    }

    var isEngineRunning: Bool { engine.isRunning }

    /// Starts the engine (if not already warm) and begins collecting samples.
    func start(deviceUID: String?) throws {
        lock.lock(); samples.removeAll(keepingCapacity: true); samples.reserveCapacity(16_000 * 60); capturing = true; lock.unlock()
        if !engine.isRunning {
            try startEngine(deviceUID: deviceUID)
        }
    }

    /// Stops collecting and hands over the audio without touching the engine,
    /// so transcription can start before the engine is torn down.
    func finishCapture() -> [Float] {
        lock.lock(); defer { lock.unlock() }
        capturing = false
        let out = samples
        samples = []
        return out
    }

    /// Stops collecting and returns the captured audio. Leaves the engine running when `keepWarm`.
    func stop(keepWarm: Bool) -> [Float] {
        let out = finishCapture()
        if !keepWarm { stopEngine() }
        return out
    }

    /// A copy of the last `maxCount` samples captured so far (for the live
    /// preview). Copies only that tail, so a long hands-free session does not
    /// duplicate its whole buffer on every preview tick.
    func snapshot(last maxCount: Int) -> [Float] {
        lock.lock(); defer { lock.unlock() }
        return Array(samples.suffix(maxCount))
    }

    var capturedSeconds: Double {
        lock.lock(); defer { lock.unlock() }
        return Double(samples.count) / Self.sampleRate
    }

    func warmUp(deviceUID: String?) {
        if !engine.isRunning { try? startEngine(deviceUID: deviceUID) }
    }

    func stopEngine() {
        if tapInstalled {
            engine.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
        engine.stop()
    }

    // MARK: - Engine

    private func startEngine(deviceUID: String?) throws {
        let input = engine.inputNode
        if let uid = deviceUID, let devID = AudioDevices.deviceID(forUID: uid), let unit = input.audioUnit {
            var id = devID
            AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &id, UInt32(MemoryLayout<AudioDeviceID>.size))
        }
        // The hardware side, not outputFormat(forBus:): after the default input
        // changes while the engine is stopped (headset connected or gone,
        // iPhone mic), outputFormat still reports the old device's rate, and
        // installTap then throws an Objective-C exception Swift can't catch.
        let inFormat = input.inputFormat(forBus: 0)
        guard inFormat.sampleRate > 0, inFormat.channelCount > 0 else {
            throw NSError(domain: "Hark", code: 1, userInfo: [NSLocalizedDescriptionKey: "No microphone input available."])
        }
        converter = AVAudioConverter(from: inFormat, to: outFormat)
        if tapInstalled { input.removeTap(onBus: 0) }
        // ~20 ms buffers keep the meter responsive and the tail short at key-up.
        let bufferSize = AVAudioFrameCount(inFormat.sampleRate * 0.02)
        input.installTap(onBus: 0, bufferSize: bufferSize, format: inFormat) { [weak self] buffer, _ in
            self?.handle(buffer)
        }
        tapInstalled = true
        engine.prepare()
        try engine.start()
    }

    private func handle(_ buffer: AVAudioPCMBuffer) {
        lock.lock()
        let active = capturing
        tapSeconds = Double(buffer.frameLength) / buffer.format.sampleRate
        lock.unlock()
        // Mic kept warm but nobody dictating: skip the resample and the level
        // update, which would otherwise redraw the UI several times a second.
        guard active, let converter else { return }
        let ratio = outFormat.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 64
        guard let out = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: capacity) else { return }
        var consumed = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if consumed { status.pointee = .noDataNow; return nil }
            consumed = true
            status.pointee = .haveData
            return buffer
        }
        guard error == nil, let ch = out.floatChannelData?[0] else { return }
        let n = Int(out.frameLength)
        let chunk = UnsafeBufferPointer(start: ch, count: n)

        var sum: Float = 0
        for v in chunk { sum += v * v }
        let rms = n > 0 ? (sum / Float(n)).squareRoot() : 0
        // Map roughly -50 dB...0 dB to 0...1.
        let db = 20 * log10(max(rms, 1e-6))
        onLevel?(max(0, min(1, (db + 50) / 50)))

        lock.lock()
        if capturing { samples.append(contentsOf: chunk) }
        lock.unlock()
    }
}

/// Lists CoreAudio input devices for the mic picker.
enum AudioDevices {
    struct Device: Identifiable, Hashable { let id: String; let name: String }

    static func inputDevices() -> [Device] {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.compactMap { id in
            guard hasInput(id), let uid = string(id, kAudioDevicePropertyDeviceUID), let name = string(id, kAudioObjectPropertyName) else { return nil }
            return Device(id: uid, name: name)
        }
    }

    static func deviceID(forUID uid: String) -> AudioDeviceID? {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size) == noErr else { return nil }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &ids) == noErr else { return nil }
        return ids.first { string($0, kAudioDevicePropertyDeviceUID) == uid }
    }

    private static func hasInput(_ id: AudioDeviceID) -> Bool {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreamConfiguration, mScope: kAudioDevicePropertyScopeInput, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &addr, 0, nil, &size) == noErr, size > 0 else { return false }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, raw) == noErr else { return false }
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return list.reduce(0) { $0 + Int($1.mNumberChannels) } > 0
    }

    private static func string(_ id: AudioDeviceID, _ selector: AudioObjectPropertySelector) -> String? {
        var addr = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &value) == noErr, let v = value else { return nil }
        return v.takeRetainedValue() as String
    }
}
