import Foundation

/// How an MP4's picture is compressed: the 8-bit H.264 every player takes, or
/// 10-bit HEVC, which keeps a soft dark gradient smooth.
///
/// **Why a second codec at all.** An 8-bit file has 256 steps from black to
/// white, and a slow dark ramp (the floor of most launch-film looks) crosses
/// only a few dozen of them across the whole picture, so it lands in the file
/// as bands tens of rows tall. Grain hides them; 10 bits removes them: four
/// times as many steps, each a quarter the size. Final Cut offers the same two
/// side by side ("H.264" and "HEVC 10-bit"), and every Apple device since 2017
/// plays both.
///
/// The choice changes nothing else about the file: the same frames, the same
/// pixels, the same budget (`VideoExportRecipe`). HEVC spends that budget
/// better, so at the same weight the picture is the cleaner of the two.
///
/// Only an MP4 has one. A GIF or a HEIC sequence is written by ImageIO and has
/// no video codec to choose.
public enum VideoCodec: String, CaseIterable, Sendable, Codable, Hashable {
    /// 8 bits a channel, plays everywhere. What every MP4 was before.
    case h264
    /// 10 bits a channel, Main10 profile.
    case hevc10 = "hevc"

    /// The name on the sheet's segmented row, as Final Cut words it.
    public var shortLabel: String {
        switch self {
        case .h264: return "H.264"
        case .hevc10: return "HEVC 10-bit"
        }
    }

    /// How many bits each channel of a decoded picture carries.
    public var bitsPerChannel: Int {
        switch self {
        case .h264: return 8
        case .hevc10: return 10
        }
    }
}
