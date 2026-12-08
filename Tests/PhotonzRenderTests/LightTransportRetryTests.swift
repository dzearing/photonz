import CoreGraphics
import Foundation
import Testing
import PhotonzCore
@testable import PhotonzRender

/// A command buffer the graphics chip drops (a timeout when the machine is
/// loaded, as GitHub's runners were on 2026-12-07 in runs 47894393654 and
/// 47912077358) is tried once more before a render gives up, and a render
/// that does give up says why.
@Suite("Real light, a dropped command buffer", .serialized)
struct LightTransportRetryTests {

    static let size = CGSize(width: 160, height: 90)

    @Test func oneDroppedCommandBufferIsTriedAgain() throws {
        let lt = try #require(LightTransport())
        lt.dropNextCommandBuffers = 1
        let frame = lt.render(LitStudio.spotScene(), size: Self.size, quality: .preview)
        #expect(frame != nil)
        #expect(lt.lastFailure == nil)
        #expect(lt.dropNextCommandBuffers == 0)
    }

    @Test func twoDroppedInARowGiveUpAndSayWhy() throws {
        let lt = try #require(LightTransport())
        lt.dropNextCommandBuffers = 2
        let frame = lt.render(LitStudio.spotScene(), size: Self.size, quality: .preview)
        #expect(frame == nil)
        let why = try #require(lt.lastFailure)
        #expect(why.contains("dropped"))
        // And the next render, with nothing dropped, draws again.
        #expect(lt.render(LitStudio.spotScene(), size: Self.size, quality: .preview) != nil)
        #expect(lt.lastFailure == nil)
    }
}
