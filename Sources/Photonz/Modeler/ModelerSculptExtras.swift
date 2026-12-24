import AppKit
import PhotonzCore
import PhotonzRender

// MARK: - A picture on a brush, regions, and parts put on the surface
//
// `modeler.html`, "A picture on any brush", "Regions" and "Insert". What each
// does is decided in PhotonzCore (`SculptTexture`, `SculptRegions`,
// `SculptInsert`); this is where the modelling view asks for it.

// MARK: Textures

extension ModelerSculpting {

    /// The picture on the brush in hand.
    var texture: SculptTexture? { desk.settings.texture }

    /// The document's layers a texture can be made of, by name, the ones
    /// being modelled left out.
    var textureLayers: [(id: UUID, name: String)] {
        guard let document = controller.editor?.document else { return [] }
        return document.allLayersTopDown.filter { layer in
            // What has a picture of its own: a photo, a shape, words, a group.
            layer.model == nil && document.canvasBounds(of: layer.id) != nil
        }.prefix(24).map { ($0.id, $0.name) }
    }

    func setTexture(_ next: SculptTexture?) {
        let tool = desk.tool
        change { $0.settings.setTexture(next, on: tool) }
    }

    func setTexture(layer id: UUID) {
        guard let made = controller.editor?.sculptTexture(layer: id) else {
            controller.say("Nothing in it to press")
            return
        }
        setTexture(made)
    }

    func setTexture(file url: URL) {
        guard let made = EditorState.sculptTexture(file: url) else {
            controller.say("Nothing in it to press")
            return
        }
        setTexture(made)
    }

    func chooseTexture() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.message = "Choose a picture to press with"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        setTexture(file: url)
    }
}

extension EditorState {

    /// Layer `id` as a brush presses through it: the box it covers of the
    /// canvas, itself alone. Nil when there is nothing in it to press.
    func sculptTexture(layer id: UUID) -> SculptTexture? {
        guard let document, let layer = document.layer(id: id), let box = document.canvasBounds(of: id) else { return nil }
        let seen = box.intersection(CGRect(origin: .zero, size: document.canvasSize))
        guard seen.width >= 1, seen.height >= 1 else { return nil }
        let scale = min(4, max(1, CGFloat(SculptTexture.most) / max(seen.width, seen.height)))
        guard let whole = DocumentRenderer().render(document, store: store, only: id, scale: scale),
              let cut = whole.cropping(to: CGRect(x: seen.minX * scale, y: seen.minY * scale, width: seen.width * scale, height: seen.height * scale).integral)
        else { return nil }
        return SculptTexture(picture: cut, name: layer.name)
    }

    static func sculptTexture(file url: URL) -> SculptTexture? {
        blueprintPicture(at: url).flatMap { SculptTexture(picture: $0, name: url.deletingPathExtension().lastPathComponent) }
    }
}

// MARK: Regions

extension ModelerSculpting {

    /// What is in none, then each region; empty with none painted.
    var regionList: [(id: Int, share: Double, hidden: Bool)] { isActive ? sculpt?.mesh.regionShares ?? [] : [] }

    /// The one Properties and the commands are about.
    var regionInHand: Int? {
        let all = regionList.map(\.id)
        return pickedRegion.flatMap { all.contains($0) ? $0 : nil } ?? all.last
    }

    /// The region under `ray` becomes the one in hand.
    func pickRegion(_ ray: ModelerRay) {
        guard let mesh = sculpt?.mesh, mesh.region != nil, let id = sculptID, let hit = controller.stage?.hit(ray, sculpt: id) else { return }
        pickedRegion = mesh.region(at: hit.point)
    }

    func can(_ word: SculptRegionWord) -> Bool {
        guard isActive, let mesh = sculpt?.mesh else { return false }
        return switch word {
        case .fromMask: mesh.mask != nil
        case .showAll: mesh.hidden != nil
        case .clear: mesh.region != nil
        case .only, .hide, .mask: mesh.region != nil && regionInHand != nil
        }
    }

    func changeRegions(_ word: SculptRegionWord, _ said: Int? = nil) {
        guard can(word), let id = sculptID, let change = word.change(said ?? regionInHand) else { return }
        cancel()
        finish()
        let had = sculpt?.mesh.regions ?? []
        controller.apply([.sculpt(.region(change, on: .id(id)))])
        if word == .fromMask { pickedRegion = sculpt?.mesh.regions.first { !had.contains($0) } }
    }

    /// A region's eye in Properties.
    func setRegion(_ r: Int, hidden: Bool) {
        guard let id = sculptID, let mesh = sculpt?.mesh else { return }
        cancel()
        finish()
        controller.apply([.sculpt(.region(hidden ? .hide(r) : .show(r), on: .id(id)))])
        if hidden, sculpt?.mesh.hidden == mesh.hidden { controller.say("Something has to show") }
    }
}

// MARK: Insert

extension ModelerSculpting {

    /// The parts and groups there are to put down: not the one being
    /// sculpted, not plants, and not copies put down already.
    var insertParts: [ModelerPart] {
        let tree = controller.partTree
        let working = Set(controller.openPart.map { [$0] + tree.ancestors(of: $0).map(\.id) } ?? [])
        return tree.all.filter { part in
            !working.contains(part.id) && !part.selfAndDescendants.contains { $0.plant != nil || working.contains($0.id) }
                && !(([part] + tree.ancestors(of: part.id)).contains { $0.isGroup && $0.name.hasSuffix(EditorState.copiesEnding) })
        }
    }

    /// The one a click puts down.
    var insertSource: ModelerPart? {
        let all = insertParts
        return all.first { $0.id == insertPart } ?? all.first
    }

    fileprivate func turnAndSink() -> (Double, Double) { (desk.settings[.turn, .insert], desk.settings[.sink, .insert]) }

    /// A copy of it on the surface at `hit`, and one across the mirror.
    func insert(at hit: SculptHit, scale: Double) {
        guard let editor = controller.editor, let layerID = controller.layerID, let part = insertSource else {
            controller.say("Make a part to insert first")
            return
        }
        finish()
        let (turn, sink) = turnAndSink()
        let one = SculptInsert(at: hit.point, normal: hit.normal, width: desk.settings.size * scale, turn: turn, sink: sink)
        if editor.insertModelPart(layerID, part.id, at: one.sides(mirror: desk.mirror)) == nil {
            controller.say("\(part.name) can't go there")
        }
    }
}
