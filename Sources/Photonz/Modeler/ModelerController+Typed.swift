import PhotonzCore
import PhotonzRender

/// A size typed on a big model is worked out, and the result cut into
/// triangles, off the main thread, so the keys, the camera and the pointer
/// never wait for it: on 24,576 faces a push takes a quarter of a second. One
/// at a time, and always the newest, so fast typing never piles work up.
/// Small models are worked out in the key press itself
/// (`ModelerSession.facesWorkedInTheKey`).
extension ModelerController {

    func workTypedAhead() {
        guard !isWorkingTyped, let stamp = session.typedToWork else { return }
        isWorkingTyped = true
        let asked = session
        Task { @MainActor [weak self] in
            let (done, cut) = await Task.detached(priority: .userInitiated) {
                let done = asked.workedTyped()
                let cut = done.preview.map { preview in
                    let shown = preview.withoutCages.withoutSculpts
                    return (body: shown, shape: ModelerViewport.Shape(shown, drawsCages: false))
                }
                return (done, cut)
            }.value
            guard let self else { return }
            isWorkingTyped = false
            var took = false
            quietly { took = $0.takeWorked(done, stamp) }
            if took {
                cutAhead = cut
                // Draws it, and starts on nothing more.
                bump()
                cutAhead = nil
            } else {
                // Another character has been typed since.
                workTypedAhead()
            }
        }
    }
}
