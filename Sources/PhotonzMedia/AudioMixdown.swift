import AVFoundation
import Foundation
import PhotonzCore

/// Turning the document's mix plan into something AVFoundation can write
/// (`docs/design/video-audio.md`).
///
/// **This is the one place an export works out what it should sound like, and
/// it does not work anything out.** `PhotonzDocument.audioMix()` already said
/// which file, where it lands, what it reads, how fast and how loud; all that
/// happens here is saying it in AVFoundation's words. The player is handed the
/// same list, so what you hear and what you export cannot be two different
/// intentions — there is only the one intention and two renderers of it.
///
/// Built to be reused: `composition(for:urls:)` hands back an audio track and
/// its volume ramps, and when video export moves onto the document path it
/// adds a video track to the same composition rather than growing a second
/// idea of what a mix is.
public enum AudioMixdown {

    public enum MixError: Error { case nothingToMix, noFileForSound, exportFailed }

    /// The composition the mix describes, and the volume ramps that go over it.
    public struct Mixed {
        public let composition: AVMutableComposition
        public let audioMix: AVMutableAudioMix
        /// How long the mix runs for, in milliseconds.
        public let durationMS: Int
        /// How loud the mix was BEFORE it was held down, so whoever asked for
        /// it can say that it was. `isOver` here means the file on disk is
        /// quieter than the plan asked for, on purpose.
        public let headroom: AudioHeadroom
    }

    /// Lay the plan into a composition.
    ///
    /// Segments are dealt onto as few tracks as they fit on: AVFoundation will
    /// not let two stretches of one track overlap, so two sounds playing at the
    /// same moment take two tracks and a voiceover after music takes the same
    /// one. That is the whole of what "several pieces play together" needs.
    ///
    /// **Nothing leaves here louder than a file can hold.** The plan is read
    /// for how loud it gets (`AudioHeadroom`) and held under full scale before
    /// a single sample is laid down, so three sounds at the level they were
    /// recorded at come out as three sounds instead of as the flat top of a
    /// clipped waveform. A mix that already fits is untouched, and holding an
    /// already-held mix down changes nothing, so it does not matter whether the
    /// caller did it first.
    ///
    /// `peaks` is the shape of each sound, which the app has already read to
    /// draw its waveform. Leave it out and the files are read here instead;
    /// pass it and the export does not read them twice.
    public static func composition(for plan: [AudioMixSegment],
                                   urls: [UUID: URL],
                                   peaks: [UUID: Waveform]? = nil) async throws -> Mixed {
        guard !plan.isEmpty else { throw MixError.nothingToMix }
        var shapes: [UUID: Waveform]
        if let peaks { shapes = peaks } else { shapes = await Self.shapes(of: plan, urls: urls) }
        let headroom = AudioHeadroom.reading(of: plan, peaks: shapes)
        let mix = AudioHeadroom.limited(plan, by: headroom)
        let composition = AVMutableComposition()
        var tracks: [AVMutableCompositionTrack] = []
        /// Where each track has been filled up to, so a segment can be dealt
        /// onto the first one that is free when it starts.
        var filledToMS: [Int] = []
        /// The level each track's last segment ended at.
        var endedAtGain: [Double] = []
        var parameters: [AVMutableAudioMixInputParameters] = []
        var durationMS = 0

        for segment in mix.sorted(by: { $0.startMS < $1.startMS }) {
            guard let url = urls[segment.sound.id] else { throw MixError.noFileForSound }
            let asset = AVURLAsset(url: url)
            guard let source = try? await asset.loadTracks(withMediaType: .audio).first
            else { continue }

            // A segment that starts the moment the last one on a track ends
            // goes on that track only where the two meet at the same level.
            // AVFoundation does not jump from one ramp's end to the next
            // ramp's start at the same instant: it glides there over the
            // whole of the next ramp, so a bar played again after a piece
            // that faded out came in 10 dB down and crept back up over a
            // second (`MusicJoinSeam`, 2026-12-03).
            let firstGain = segment.ramps.first?.fromGain ?? 1
            let index = tracks.indices.first {
                filledToMS[$0] < segment.startMS
                    || (filledToMS[$0] == segment.startMS && abs(endedAtGain[$0] - firstGain) < 0.001)
            } ?? tracks.count
            if index == tracks.count {
                guard let track = composition.addMutableTrack(
                    withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
                else { continue }
                tracks.append(track)
                filledToMS.append(0)
                endedAtGain.append(1)
                parameters.append(AVMutableAudioMixInputParameters(track: track))
            }
            let track = tracks[index]

            // What to read out of the file, and where to put it. A piece
            // playing faster reads MORE of the file into the same stretch of
            // timeline, which is what `sourceLengthMS` already says.
            let read = CMTimeRange(start: ms(segment.sourceInMS),
                                   duration: ms(max(1, segment.sourceLengthMS)))
            let at = ms(segment.startMS)
            do {
                try track.insertTimeRange(read, of: source, at: at)
            } catch {
                continue
            }
            // ...and then squeezed or stretched to the length it occupies, which
            // is what makes a piece at 200% play twice as fast and rise in
            // pitch, exactly as its picture does.
            //
            // On its own track and nowhere else. Scaling the COMPOSITION scales
            // every track over that stretch, so a clip at 200% squeezed the
            // music playing beside it into half the time and left a hole where
            // it should have handed over to the next loop (2026-11-26, the
            // sizzle reel silent from 14.36 to 15.04 s).
            if segment.speedPercent != ClipPiece.asRecordedPercent {
                track.scaleTimeRange(CMTimeRange(start: at, duration: read.duration),
                                     toDuration: ms(segment.lengthMS))
            }
            // A track waits for its next segment at the level that segment
            // starts at. Left alone it waits at full volume (a new track) or
            // wherever its last segment ended, and AVFoundation slides from
            // there to a ramp's first level over a few milliseconds: a sound
            // that should fade in from silence starts with a blip at full
            // volume (the cleaned side of a seam, `SectionCleaningSeam`).
            if segment.startMS > filledToMS[index], let first = segment.ramps.first {
                parameters[index].setVolume(Float(first.fromGain), at: ms(filledToMS[index]))
            }
            filledToMS[index] = segment.endMS
            endedAtGain[index] = segment.ramps.last?.toGain ?? 1
            durationMS = max(durationMS, segment.endMS)

            for ramp in segment.ramps where ramp.toMS > ramp.fromMS {
                parameters[index].setVolumeRamp(
                    fromStartVolume: Float(ramp.fromGain), toEndVolume: Float(ramp.toGain),
                    timeRange: CMTimeRange(start: ms(ramp.fromMS),
                                           duration: ms(ramp.toMS - ramp.fromMS)))
            }
        }

        guard !tracks.isEmpty else { throw MixError.nothingToMix }
        let audioMix = AVMutableAudioMix()
        audioMix.inputParameters = parameters
        return Mixed(composition: composition, audioMix: audioMix, durationMS: durationMS,
                     headroom: headroom)
    }

    /// The shape of every sound the plan plays, read off the files.
    ///
    /// Only used when the caller has none to hand. The app always does — the
    /// timeline read them to draw the waveforms — so this is the path a test or
    /// a headless export takes.
    static func shapes(of mix: [AudioMixSegment], urls: [UUID: URL]) async -> [UUID: Waveform] {
        var found: [UUID: Waveform] = [:]
        for sound in mix.flatMap(\.soundsToMeasure) where found[sound.id] == nil {
            guard let url = urls[sound.id],
                  let reading = await SoundFile.read(at: url), !reading.waveform.isEmpty
            else { continue }
            found[sound.id] = reading.waveform
        }
        return found
    }

    /// Write the mix out as one sound file.
    ///
    /// An m4a, because it is what every Mac plays without being asked twice.
    /// The picture is not in it: this is the mix on its own, which is what the
    /// Audio menu's Export Sound means and what makes the mix checkable by ear
    /// before there is any video export to check it inside of.
    /// Hands back how loud the mix was before it was written, so the app can
    /// say in its notice that it had to be held down.
    @discardableResult
    public static func write(_ mix: [AudioMixSegment], urls: [UUID: URL],
                             to destination: URL,
                             peaks: [UUID: Waveform]? = nil) async throws -> AudioHeadroom {
        let mixed = try await composition(for: mix, urls: urls, peaks: peaks)
        // AAC at 256 kbps, 48 kHz stereo (`MusicQualitySound`): the export
        // preset's own rate was 77 to 165 kbps and dulled the top octave.
        do {
            try await MusicQualitySound.write(mixed.composition, audioMix: mixed.audioMix, to: destination)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw MixError.exportFailed
        }
        return mixed.headroom
    }

    private static func ms(_ value: Int) -> CMTime {
        CMTime(value: CMTimeValue(max(0, value)), timescale: 1000)
    }
}

extension AudioMixdown {

    /// The mix as samples: the same composition and volume ramps an export
    /// writes, read back as 32-bit floats, interleaved stereo at `rate`, and
    /// padded with silence to `lengthMS`, since the composition ends where its
    /// last sound ends and a silent tail is part of what is heard
    /// (`watch_video`, `VideoWatch.Sound`). Nothing to mix is that long a
    /// silence.
    public static func samples(of mix: [AudioMixSegment], urls: [UUID: URL], lengthMS: Int,
                               rate: Double = 48_000) async throws -> VideoWatch.Sound {
        let frames = Int(Double(max(0, lengthMS)) / 1000 * rate)
        var samples = [Float]()
        samples.reserveCapacity(frames * 2)
        if !mix.isEmpty {
            let mixed = try await composition(for: mix, urls: urls)
            let tracks = try await mixed.composition.loadTracks(withMediaType: .audio)
            if !tracks.isEmpty {
                let reader = try AVAssetReader(asset: mixed.composition)
                let output = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: [
                    AVFormatIDKey: kAudioFormatLinearPCM,
                    AVSampleRateKey: rate,
                    AVNumberOfChannelsKey: 2,
                    AVLinearPCMBitDepthKey: 32,
                    AVLinearPCMIsFloatKey: true,
                    AVLinearPCMIsNonInterleaved: false,
                    AVLinearPCMIsBigEndianKey: false,
                ])
                output.audioMix = mixed.audioMix
                reader.add(output)
                guard reader.startReading() else { throw MixError.exportFailed }
                while samples.count < frames * 2, let buffer = output.copyNextSampleBuffer() {
                    guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
                    let bytes = CMBlockBufferGetDataLength(block)
                    var chunk = [Float](repeating: 0, count: bytes / MemoryLayout<Float>.size)
                    let status = chunk.withUnsafeMutableBytes { raw -> OSStatus in
                        guard let base = raw.baseAddress else { return -1 }
                        return CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: bytes, destination: base)
                    }
                    if status == kCMBlockBufferNoErr { samples.append(contentsOf: chunk) }
                }
                reader.cancelReading()
            }
        }
        if samples.count > frames * 2 { samples.removeLast(samples.count - frames * 2) }
        if samples.count < frames * 2 { samples.append(contentsOf: [Float](repeating: 0, count: frames * 2 - samples.count)) }
        return VideoWatch.Sound(samples: samples, channels: 2, rate: rate)
    }
}
