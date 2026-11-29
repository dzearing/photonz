#if PHOTONZ_PLAYTEST
import CoreAudio
import Foundation

/// The Mac's sound output, changed the way another app or a new device
/// changes it, for a walk that checks the sound carries on through it
/// (`soundOutputRateFlip`, task `sound-keeps-playing-after-the-mac-s-audio-output`).
/// Probe builds only.
///
/// It changes one thing: the rate the default output runs at, between the
/// two rates nearly every Mac output offers (48 kHz and 44.1 kHz). That is
/// exactly what an engine sees when headphones with another rate take over,
/// or when Audio MIDI Setup or a music app sets the rate, and it is the change
/// that left Photonz silent until pause and play (reproduced 2026-11-28).
///
/// The rate is ALWAYS put back: by a second flip, by the end of the walk
/// (`putBack`, from the harness's finish), and if the probe died with it
/// changed, by the next walk to start (`putBackLeftover`), from a note left in
/// the temporary folder.
enum PlaytestSoundOutput {

    /// What the walk changed, so it can be put back.
    struct Changed: Codable {
        let device: AudioObjectID
        let fromRate: Double
        let toRate: Double
    }

    nonisolated(unsafe) private static var changed: Changed?

    private static var noteURL: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("photonz-probe-sound-rate.json")
    }

    /// The default output device, or nil without one.
    static func defaultOutput() -> AudioObjectID? {
        var device = AudioObjectID(0)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil,
                                                &size, &device)
        return status == noErr && device != 0 ? device : nil
    }

    /// The rate `device` runs at now.
    static func rate(of device: AudioObjectID) -> Double? {
        var rate = Float64(0)
        var size = UInt32(MemoryLayout<Float64>.size)
        var address = rateAddress
        let status = AudioObjectGetPropertyData(device, &address, 0, nil, &size, &rate)
        return status == noErr && rate > 0 ? rate : nil
    }

    /// Every rate `device` can be set to: ranges collapsed to their ends,
    /// which for an output is the list of single rates it offers.
    static func rates(of device: AudioObjectID) -> [Double] {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyAvailableNominalSampleRates,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size = UInt32(0)
        guard AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ranges = [AudioValueRange](repeating: AudioValueRange(), count: Int(size) / MemoryLayout<AudioValueRange>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &ranges) == noErr else { return [] }
        return Array(Set(ranges.flatMap { [$0.mMinimum, $0.mMaximum] })).sorted()
    }

    private static var rateAddress: AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyNominalSampleRate,
                                   mScope: kAudioObjectPropertyScopeGlobal,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    @discardableResult
    private static func set(_ device: AudioObjectID, rate: Double) -> Bool {
        var value = Float64(rate)
        var address = rateAddress
        return AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<Float64>.size), &value)
            == noErr
    }

    /// Change the default output's rate, or put it back if this walk already
    /// changed it. Returns what was done, in words, or throws a reason it
    /// could not be.
    static func flip() throws -> (words: String, putBack: Bool) {
        if let changed {
            set(changed.device, rate: changed.fromRate)
            self.changed = nil
            try? FileManager.default.removeItem(at: noteURL)
            return ("put the output back from \(khz(changed.toRate)) to \(khz(changed.fromRate))", true)
        }
        guard let device = defaultOutput(), let now = rate(of: device) else {
            throw FlipFailure(reason: "this Mac has no sound output whose rate can be read")
        }
        let offered = rates(of: device)
        let wanted: Double = now == 44_100 ? 48_000 : 44_100
        guard offered.contains(wanted) else {
            throw FlipFailure(reason: "the sound output runs at \(khz(now)) and offers only "
                + offered.map(khz).joined(separator: ", ") + ", so there is no second rate to change it to")
        }
        let record = Changed(device: device, fromRate: now, toRate: wanted)
        // Written down BEFORE the change, so a probe that dies straight after
        // it still leaves the way back.
        if let data = try? JSONEncoder().encode(record) { try? data.write(to: noteURL) }
        guard set(device, rate: wanted) else {
            try? FileManager.default.removeItem(at: noteURL)
            throw FlipFailure(reason: "the sound output would not change from \(khz(now)) to \(khz(wanted))")
        }
        changed = record
        return ("changed the output from \(khz(now)) to \(khz(wanted))", false)
    }

    /// Put the rate back if this walk left it changed. Words for the log when
    /// it did, nil when there was nothing to do.
    static func putBack() -> String? {
        guard changed != nil, let done = try? flip() else { return nil }
        return done.words
    }

    /// A rate a probe changed and died before putting back, put back now.
    static func putBackLeftover() -> String? {
        guard changed == nil, let data = try? Data(contentsOf: noteURL),
              let record = try? JSONDecoder().decode(Changed.self, from: data) else { return nil }
        try? FileManager.default.removeItem(at: noteURL)
        guard rate(of: record.device) == record.toRate else { return nil }
        set(record.device, rate: record.fromRate)
        return "put the sound output back to \(khz(record.fromRate)), left at \(khz(record.toRate)) by a walk "
            + "that ended before it could"
    }

    static func khz(_ rate: Double) -> String {
        String(format: rate.truncatingRemainder(dividingBy: 1000) == 0 ? "%.0f kHz" : "%.1f kHz", rate / 1000)
    }

    struct FlipFailure: Error {
        let reason: String
    }
}
#endif
